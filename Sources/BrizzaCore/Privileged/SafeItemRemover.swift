import Foundation

/// Remove ou move um item já autorizado pela política sem nunca seguir atalhos (symlinks).
///
/// A pasta pai é aberta uma vez, recusando qualquer atalho no caminho; a partir daí tudo
/// acontece pelo nome dentro dessa pasta aberta. Se alguém trocar uma pasta por um atalho
/// depois da checagem, a abertura falha em vez de apagar o destino do atalho.
/// Se o item for um atalho, some só o atalho.
public enum SafeItemRemover {
    public struct Failure: Error, LocalizedError, Equatable {
        public let operation: String
        public let code: Int32

        public var errorDescription: String? {
            "\(operation): \(String(cString: strerror(code)))"
        }
    }

    #if canImport(Darwin)
    /// `O_NOFOLLOW_ANY` (macOS 11+): falha se qualquer parte do caminho for um atalho.
    private static let noFollowAnyFlag: Int32 = 0x2000_0000
    #else
    private static let noFollowAnyFlag: Int32 = O_NOFOLLOW
    #endif

    /// Apaga o item (arquivo, atalho ou pasta inteira).
    public static func remove(_ item: PrivilegedPathPolicy.ResolvedItem) throws {
        let parent = try openDirectory(item.parentPath)
        defer { close(parent) }
        try removeEntry(named: item.name, in: parent)
    }

    /// Move o item para dentro de `directory` (pasta do próprio serviço) com o nome `newName`.
    public static func move(_ item: PrivilegedPathPolicy.ResolvedItem, intoDirectory directory: String, as newName: String) throws {
        let parent = try openDirectory(item.parentPath)
        defer { close(parent) }
        let destination = try openDirectory(directory)
        defer { close(destination) }
        guard renameat(parent, item.name, destination, newName) == 0 else {
            throw Failure(operation: "mover \(item.name)", code: errno)
        }
    }

    private static func openDirectory(_ path: String) throws -> Int32 {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | noFollowAnyFlag)
        guard descriptor >= 0 else { throw Failure(operation: "abrir \(path)", code: errno) }
        return descriptor
    }

    private static func removeEntry(named name: String, in directory: Int32) throws {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw Failure(operation: "conferir \(name)", code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            guard unlinkat(directory, name, 0) == 0 else { throw Failure(operation: "apagar \(name)", code: errno) }
            return
        }

        let child = openat(directory, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard child >= 0 else { throw Failure(operation: "abrir \(name)", code: errno) }
        defer { close(child) }
        for entry in try entries(of: child) {
            try removeEntry(named: entry, in: child)
        }
        guard unlinkat(directory, name, AT_REMOVEDIR) == 0 else {
            throw Failure(operation: "apagar pasta \(name)", code: errno)
        }
    }

    /// Nomes dentro de uma pasta já aberta (sem "." e "..").
    private static func entries(of directory: Int32) throws -> [String] {
        let copy = dup(directory)
        guard copy >= 0 else { throw Failure(operation: "listar pasta", code: errno) }
        guard let stream = fdopendir(copy) else {
            let code = errno
            close(copy)
            throw Failure(operation: "listar pasta", code: code)
        }
        defer { closedir(stream) }

        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { buffer in
                String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            names.append(name)
        }
        return names
    }
}
