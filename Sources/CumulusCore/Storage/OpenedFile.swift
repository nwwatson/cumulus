import Foundation
import NIOCore
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// A file `AttachmentMiddleware` serves, opened once and streamed from that
/// descriptor (#558, ADR 0084 amended 2026-12-17). The open is the existence
/// check: a file removed before it is a 404 for the caller, and one removed
/// after it is still sent whole, because the descriptor names the inode.
///
/// It replaces Vapor's `asyncStreamFile(at:)`, which looked the path up and
/// opened it again by name while the response was being written, so a
/// `purge` in between answered a 500 or cut a started body. `Range` is not
/// honoured; ETag, `Last-Modified` and the 304 are Vapor's, byte for byte.
///
/// The descriptor is closed by `deinit` and nothing else, so dropping the
/// response in any way (a `HEAD`, a replaced response, a client gone before
/// the write) closes it and nothing can trap.
final class OpenedFile: Sendable {
    /// The path it was opened at, for errors.
    let path: String
    let descriptor: Int32
    /// The size `fstat` gave at open; the body is exactly this many bytes.
    let size: Int
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int

    private init(path: String, descriptor: Int32, size: Int, modifiedSeconds: Int, modifiedNanoseconds: Int) {
        self.path = path
        self.descriptor = descriptor
        self.size = size
        self.modifiedSeconds = modifiedSeconds
        self.modifiedNanoseconds = modifiedNanoseconds
    }

    deinit {
        close(descriptor)
    }

    /// Opens the regular file at `path` (following symlinks, as `stat`
    /// does), or `nil` when there is none: missing, a path through a
    /// non-directory, or not a regular file. Any other failure throws.
    static func open(_ path: String) throws(OpenedFileError) -> OpenedFile? {
        let descriptor = openReadOnly(path)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw OpenedFileError(path: path, operation: .open, code: code)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            let code = errno
            close(descriptor)
            throw OpenedFileError(path: path, operation: .fstat, code: code)
        }
        guard (status.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            return nil
        }
        #if canImport(Darwin)
            let modified = status.st_mtimespec
        #else
            let modified = status.st_mtim
        #endif
        return OpenedFile(
            path: path, descriptor: descriptor, size: Int(status.st_size),
            modifiedSeconds: Int(modified.tv_sec),
            modifiedNanoseconds: Int(modified.tv_nsec))
    }

    /// The response for this file as `mediaType`: a 304 when the request's
    /// `If-None-Match` is the ETag, else a 200 that streams the whole file
    /// from the descriptor in 128 KiB reads on the application's thread
    /// pool. Mirrors Vapor 4.122.1's `asyncStreamFile(at:)` without `Range`.
    func response(mediaType: HTTPMediaType, on request: Request) -> Response {
        // Vapor's format: modification time in epoch seconds, then the size.
        let eTag = "\"\(modifiedSeconds)-\(size)\""
        var headers = HTTPHeaders()
        headers.lastModified = HTTPHeaders.LastModified(
            Date(
                timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1_000_000_000))
        headers.replaceOrAdd(name: .eTag, value: eTag)
        if request.headers.first(name: .ifNoneMatch) == eTag {
            // RFC 9110 15.4.5: the 304 carries the length a 200 would have.
            headers.replaceOrAdd(name: .contentLength, value: size.description)
            return Response(status: .notModified, version: .http1_1, headersNoUpdate: headers, body: .empty)
        }
        let response = Response(status: .ok, headers: headers)
        response.headers.contentType = mediaType
        let threadPool = request.application.threadPool
        let allocator = request.byteBufferAllocator
        response.body = Response.Body(
            managedAsyncStream: { writer in
                try await self.write(to: writer, threadPool: threadPool, allocator: allocator)
            }, count: size, byteBufferAllocator: allocator)
        return response
    }

    /// Writes exactly `size` bytes from offset 0, one chunk per thread-pool
    /// job; Vapor fails the response on any other count.
    private func write(
        to writer: any AsyncBodyStreamWriter, threadPool: NIOThreadPool, allocator: ByteBufferAllocator
    ) async throws {
        var offset = 0
        while offset < size {
            let start = offset
            let wanted = min(NonBlockingFileIO.defaultChunkSize, size - offset)
            let buffer = try await threadPool.runIfActive { () throws -> ByteBuffer in
                var buffer = allocator.buffer(capacity: wanted)
                try buffer.writeWithUnsafeMutableBytes(minimumWritableBytes: wanted) { pointer in
                    try self.read(into: pointer, count: wanted, at: start)
                }
                return buffer
            }
            try await writer.writeBuffer(buffer)
            offset += wanted
        }
    }

    /// Fills the first `count` bytes of `pointer` from `offset`. Blocking:
    /// run only on the thread pool. Throws on a read error, and on an end of
    /// file before `count` bytes (the file was truncated in place).
    private func read(into pointer: UnsafeMutableRawBufferPointer, count: Int, at offset: Int)
        throws(OpenedFileError)
        -> Int
    {
        var filled = 0
        while filled < count {
            let result = pread(
                descriptor, pointer.baseAddress! + filled, count - filled, off_t(offset + filled))
            if result < 0, errno == EINTR { continue }
            guard result >= 0 else { throw OpenedFileError(path: path, operation: .pread, code: errno) }
            guard result > 0 else { throw OpenedFileError(path: path, operation: .pread, code: EIO) }
            filled += result
        }
        return filled
    }
}

/// `open(2)` for reading, retried on `EINTR`; at file scope because
/// `OpenedFile.open` would shadow the C function inside the class.
///
/// `O_CLOEXEC`: on Linux a child `Process` closes only the descriptors that
/// existed when it listed them, so one opened without it while `vips` is
/// being spawned would live on in that child (#531). `O_NONBLOCK` does
/// nothing for a regular file; it keeps the open from hanging on a FIFO,
/// which the `stat` check this replaced refused before opening.
private func openReadOnly(_ path: String) -> Int32 {
    while true {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        if descriptor == -1, errno == EINTR { continue }
        return descriptor
    }
}

/// A served file could not be opened, examined or read for a reason other
/// than its absence. Internal: the middleware lets it become a logged 500
/// (ADR 0084, amended for #558).
struct OpenedFileError: Error, CustomStringConvertible {
    enum Operation: String, Sendable {
        case open, fstat, pread
    }

    let path: String
    let operation: Operation
    let code: Int32

    /// The errno by name and number, not `strerror`'s message: `strerror` is
    /// not thread-safe, and `strerror_r` is spelled differently on Darwin
    /// and Glibc.
    var description: String {
        let name = Self.names.first { $0.code == code }.map { "\($0.name) " } ?? ""
        return "\(operation.rawValue) \(path) failed: \(name)(errno \(code))"
    }

    /// The errnos `open`, `fstat` and `pread` give that are not a missing
    /// file; any other is printed by number alone.
    private static let names: [(code: Int32, name: String)] = [
        (EACCES, "EACCES"), (EPERM, "EPERM"), (EMFILE, "EMFILE"), (ENFILE, "ENFILE"), (EIO, "EIO"),
        (ELOOP, "ELOOP"), (ENAMETOOLONG, "ENAMETOOLONG"), (ENOMEM, "ENOMEM"), (EOVERFLOW, "EOVERFLOW"),
        (EBADF, "EBADF"),
    ]
}
