import Foundation

// Discovery suggests an address. Pairing still requires the code on the TV.
final class Discovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    let browser = NetServiceBrowser()
    var services = [NetService]()
    var found: ((String) -> Void)?
    func start() {
        browser.delegate = self
        browser.searchForServices(ofType: "_castroom._tcp.", inDomain: "local.")
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 6)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
    }
    func netServiceDidResolveAddress(_ service: NetService) {
        guard service.port == 49716, services.contains(service) else { return }
        for bytes in service.addresses ?? [] where bytes.count == MemoryLayout<sockaddr_in>.size {
            var address = sockaddr_in()
            _ = withUnsafeMutableBytes(of: &address) { bytes.copyBytes(to: $0) }
            guard address.sin_family == AF_INET else {continue}
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(buffer.count)) != nil {
                found?(String(cString: buffer))
                return
            }
        }
    }
}
