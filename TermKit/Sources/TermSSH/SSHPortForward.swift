import Citadel
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

/// A port on this device that reaches a port on the server, like `ssh -L`: a web app the agent started on
/// the server's `localhost:3000` opens in the app at `http://127.0.0.1:<localPort>`.
public final class SSHPortForward: @unchecked Sendable {
    /// The port on 127.0.0.1 that forwards.
    public let localPort: Int
    /// Where it goes, as the server sees it.
    public let targetHost: String
    public let targetPort: Int
    private let listener: Channel

    init(listener: Channel, localPort: Int, targetHost: String, targetPort: Int) {
        self.listener = listener
        self.localPort = localPort
        self.targetHost = targetHost
        self.targetPort = targetPort
    }

    public var localURL: URL { URL(string: "http://127.0.0.1:\(localPort)/")! }

    /// Stops listening. Connections already open end with the SSH connection.
    public func close() async {
        try? await listener.close()
    }
}

extension SSHConnection {
    /// Listens on 127.0.0.1 (a free port) and sends every connection to `targetHost:targetPort` through the
    /// server, over this connection's SSH session.
    public func forwardLocalPort(toHost targetHost: String = "127.0.0.1", port targetPort: Int) async throws -> SSHPortForward {
        let client = self.client
        // The listener lives on the SSH session's event loop, so both halves of each glued pair do too.
        let loop = client.eventLoop
        let listener = try await ServerBootstrap(group: loop)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .childChannelInitializer { inbound in
                let originator = inbound.remoteAddress ?? (try? SocketAddress(ipAddress: "127.0.0.1", port: 0))
                guard let originator else { return inbound.eventLoop.makeFailedFuture(ChannelError.inappropriateOperationForState) }
                let settings = SSHChannelType.DirectTCPIP(
                    targetHost: targetHost, targetPort: targetPort, originatorAddress: originator)
                let (ours, theirs) = GlueHandler.matchedPair()
                let opened = inbound.eventLoop.makePromise(of: Void.self)
                opened.completeWithTask {
                    _ = try await client.createDirectTCPIPChannel(using: settings) { child in
                        child.pipeline.addHandler(ours)
                    }
                }
                return opened.futureResult.flatMap {
                    inbound.pipeline.addHandler(theirs)
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        guard let port = listener.localAddress?.port else {
            try? await listener.close()
            throw ChannelError.inappropriateOperationForState
        }
        return SSHPortForward(listener: listener, localPort: port, targetHost: targetHost, targetPort: targetPort)
    }
}
