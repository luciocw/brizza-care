import Foundation

/// Regras do que o serviço com privilégios aceita remover ou mover.
/// Tudo que chega do app passa por aqui: um bug na interface não consegue apagar o sistema.
///
/// O disco do Mac não diferencia maiúsculas, então todas as comparações também não diferenciam.
/// Atalhos (symlinks) são resolvidos antes de validar: vale para onde o caminho leva de verdade.
public enum PrivilegedPathPolicy {
    public enum Verdict: Equatable, Sendable {
        case allowed
        case denied(String)
    }

    /// Item já conferido: pasta pai real (sem atalhos no caminho) e o nome do item dentro dela.
    /// É sempre por aqui que o serviço remove ou move, nunca pelo texto que veio do app.
    public struct ResolvedItem: Equatable, Sendable {
        public let parentPath: String
        public let name: String

        public var path: String {
            parentPath == "/" ? "/" + name : parentPath + "/" + name
        }
    }

    public enum Authorization: Equatable, Sendable {
        case allowed(ResolvedItem)
        case denied(String)
    }

    /// Pastas cujo conteúdo pode ser removido (nunca a pasta em si).
    static let removableRoots = [
        "/Library/Caches/",
        "/Library/Logs/",
        "/Library/Application Support/",
        "/Library/Preferences/",
        "/Library/LaunchAgents/",
        "/Library/LaunchDaemons/",
        "/Library/PrivilegedHelperTools/",
        "/Library/Internet Plug-Ins/",
        "/Library/Audio/Plug-Ins/",
        "/Applications/",
        "/Users/Shared/"
    ]

    /// Nunca, em hipótese nenhuma.
    static let forbiddenPrefixes = [
        "/System/", "/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/lib/", "/usr/libexec/",
        "/private/var/db/", "/Library/Apple/", "/Library/Application Support/BrizzaCare/Desativados/"
    ]

    private static let foldedRemovableRoots: [String] = removableRoots.map(folded)
    private static let foldedForbiddenPrefixes: [String] = forbiddenPrefixes.map(folded)

    /// Forma usada nas comparações: sem diferença de maiúsculas nem de acentos compostos/decompostos.
    static func folded(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }

    public static func validate(_ path: String) -> Verdict {
        switch authorize(path) {
        case .allowed: return .allowed
        case .denied(let reason): return .denied(reason)
        }
    }

    /// Confere o caminho como texto, resolve os atalhos e confere de novo o caminho real.
    /// Se o próprio item for um atalho, o destino dele também precisa estar numa pasta permitida;
    /// ainda assim, só o atalho é removido (o item devolvido aponta para ele, não para o destino).
    public static func authorize(_ path: String) -> Authorization {
        if case .denied(let reason) = validateText(path) { return .denied(reason) }

        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return .denied("caminho inválido") }
        let name = String(trimmed[trimmed.index(after: slash)...])
        let parent = slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
        guard !name.isEmpty else { return .denied("caminho inválido") }

        guard let realParent = resolveExistingPrefix(parent) else {
            return .denied("não foi possível conferir o caminho real")
        }
        let item = ResolvedItem(parentPath: realParent, name: name)
        if case .denied = validateText(item.path) {
            return .denied("o caminho real fica fora das pastas permitidas")
        }

        guard isSymbolicLink(item.path) else { return .allowed(item) }
        guard let target = realPath(item.path) else { return .denied("atalho quebrado") }
        if case .denied = validateText(target) {
            return .denied("atalho que aponta para fora das pastas permitidas")
        }
        return .allowed(item)
    }

    /// Regras sobre o texto do caminho, sem olhar o disco.
    static func validateText(_ path: String) -> Verdict {
        guard path.hasPrefix("/") else { return .denied("caminho relativo") }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") || components.contains(".") {
            return .denied("caminho com '..'")
        }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        let normalized = folded(trimmed)
        if foldedForbiddenPrefixes.contains(where: { normalized.hasPrefix($0) || normalized + "/" == $0 }) {
            return .denied("pasta protegida do sistema")
        }
        guard let root = foldedRemovableRoots.first(where: { normalized.hasPrefix($0) }) else {
            return .denied("fora das pastas permitidas")
        }
        let remainder = normalized.dropFirst(root.count)
        guard !remainder.isEmpty else { return .denied("a própria pasta raiz") }

        let firstComponent = remainder.split(separator: "/").first.map(String.init) ?? ""
        if firstComponent.hasPrefix("com.apple.") {
            return .denied("item da Apple")
        }
        if root == folded("/Applications/"), firstComponent == "utilities" || firstComponent == folded("Utilitários") {
            // Só apps inteiros (ou o que estiver dentro de uma pasta de app de terceiros).
            return .denied("apps do sistema")
        }
        if root == folded("/Library/Application Support/"), firstComponent == "brizzacare" {
            let rest = remainder.dropFirst(firstComponent.count)
            guard rest.hasPrefix("/quarentena/") else { return .denied("arquivos do próprio Brizza Care") }
        }
        return .allowed
    }

    /// Caminho real da parte que existe no disco (com todos os atalhos resolvidos),
    /// seguido do restante, que ainda não existe e por isso não pode ser atalho.
    static func resolveExistingPrefix(_ path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        for count in stride(from: components.count, through: 0, by: -1) {
            let prefix = "/" + components.prefix(count).joined(separator: "/")
            guard exists(prefix) else { continue }
            guard let real = realPath(prefix) else { return nil }
            let rest = components.dropFirst(count)
            guard !rest.isEmpty else { return real }
            return (real == "/" ? "" : real) + "/" + rest.joined(separator: "/")
        }
        return nil
    }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private static func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Item de inicialização do sistema que pode ser ligado e desligado.
    public static func validateLaunchItem(_ path: String) -> Verdict {
        let allowedFolders = ["/Library/LaunchAgents/", "/Library/LaunchDaemons/"]
        guard
            let folder = allowedFolders.first(where: { path.hasPrefix($0) }),
            path.hasSuffix(".plist")
        else { return .denied("não é um item de inicialização") }
        let name = String(path.dropFirst(folder.count))
        if name.contains("/") || name.contains("..") { return .denied("caminho inválido") }
        let foldedName = folded(name)
        if foldedName.hasPrefix("com.apple.") { return .denied("item da Apple") }
        if foldedName.hasPrefix(folded(AppIdentity.helperLabel)) { return .denied("o próprio serviço do Brizza Care") }
        return .allowed
    }
}
