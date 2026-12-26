import Foundation

/// Identificadores e caminhos fixos do app e do serviço.
public enum AppIdentity {
    public static let bundleIdentifier = "com.luciocw.brizzacare"
    public static let appName = "Brizza Care"
    public static let helperLabel = "com.luciocw.brizzacare.helper"
    /// Nome do serviço XPC publicado pelo launchd para o app conversar com o serviço.
    public static let helperMachService = "com.luciocw.brizzacare.helper.xpc"
    public static let helperExecutable = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/brizza-helper")
    public static let helperPlist = URL(fileURLWithPath: "/Library/LaunchDaemons/\(helperLabel).plist")
    /// Pasta compartilhada entre app e serviço (root:admin, 775).
    public static let sharedDirectory = URL(fileURLWithPath: "/Library/Application Support/BrizzaCare", isDirectory: true)
    /// Itens de sistema removidos ficam aqui por um tempo, para dar para desfazer.
    public static let quarantineDirectory = sharedDirectory.appendingPathComponent("Quarentena", isDirectory: true)
    /// Itens de inicialização do sistema desativados pelo app.
    public static let disabledSystemLaunchItems = sharedDirectory.appendingPathComponent("Desativados", isDirectory: true)
    /// Versão do protocolo entre app e serviço. Mudou? O app pede para atualizar o serviço.
    /// Suba também quando só o comportamento do serviço mudar, para a correção chegar a quem já instalou.
    public static let helperProtocolVersion = 4

    /// Instalações antigas, migradas automaticamente pelo instalador do serviço.
    public enum Legacy {
        /// ChargeCap 1.0.
        public static let label = "com.luciocw.chargecap.daemon"
        public static let directory = URL(fileURLWithPath: "/Library/Application Support/ChargeCap", isDirectory: true)
        /// Primeira versão do app completo, quando ainda se chamava MacCare.
        public static let macCareLabel = "com.luciocw.maccare.helper"
        public static let macCareDirectory = URL(fileURLWithPath: "/Library/Application Support/MacCare", isDirectory: true)
        public static let macCareUserFolder = "Application Support/MacCare"
    }
}

/// Pastas do usuário usadas pelo app (sem privilégios).
public struct UserPaths: Sendable {
    public let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
    public var appSupport: URL {
        library.appendingPathComponent("Application Support/BrizzaCare", isDirectory: true)
    }
    public var historyFile: URL { appSupport.appendingPathComponent("historico.json") }
    public var batteryHealthFile: URL { appSupport.appendingPathComponent("saude-bateria.json") }
    /// Pasta do usuário da versão que se chamava MacCare (histórico e itens desativados).
    public var legacyAppSupport: URL {
        library.appendingPathComponent(AppIdentity.Legacy.macCareUserFolder, isDirectory: true)
    }

    /// Leva histórico e itens desativados da versão MacCare para a pasta nova, uma vez só.
    public func migrateLegacyFolderIfNeeded() {
        let manager = FileManager.default
        guard manager.fileExists(atPath: legacyAppSupport.path), !manager.fileExists(atPath: appSupport.path) else { return }
        try? manager.createDirectory(at: appSupport.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? manager.moveItem(at: legacyAppSupport, to: appSupport)
    }

    public var disabledLaunchAgents: URL {
        appSupport.appendingPathComponent("Itens desativados", isDirectory: true)
    }
}
