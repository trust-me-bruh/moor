import AppKit
func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
func spec(_ p: String, in c: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
    let r = NSAppleEventDescriptor.record()
    r.setDescriptor(.init(typeCode: code("prop")), forKeyword: code("want"))
    r.setDescriptor(.init(enumCode: code("prop")), forKeyword: code("form"))
    r.setDescriptor(.init(typeCode: code(p)), forKeyword: code("seld"))
    r.setDescriptor(c, forKeyword: code("from"))
    return r.coerce(toDescriptorType: code("obj "))!
}
func send(_ pid: pid_t, _ cls: String, _ id: String, _ d: NSAppleEventDescriptor? = nil, flags: UInt = 0x20000) -> String {
    let e = NSAppleEventDescriptor(eventClass: code(cls), eventID: code(id), targetDescriptor: .init(processIdentifier: pid), returnID: -1, transactionID: 0)
    if let d { e.setParam(d, forKeyword: code("----")) }
    let t = Date()
    do {
        let r = try e.sendEvent(options: .init(rawValue: 0x3 | 0x10 | flags), timeout: 3)
        let ms = Int(Date().timeIntervalSince(t) * 1000)
        let s = r.description
        return "\(ms)ms \(s.prefix(300)) len \(r.paramDescriptor(forKeyword: code("----"))?.data.count ?? -1) errn \(r.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0)"
    } catch { return "THROW \((error as NSError).domain) \((error as NSError).code)" }
}
for id in ["com.apple.Music", "com.spotify.client"] {
    guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { print(id, "not running"); continue }
    let p = a.processIdentifier
    DispatchQueue.global().sync {}
    let q = DispatchQueue(label: "q"); let done = DispatchSemaphore(value: 0)
    q.async {
        print("==", id, "main:", Thread.isMainThread)
        print("state", send(p, "core", "getd", spec("pPlS")))
        let t = spec("pTrk")
        for x in ["pnam","pArt","pAlb","aUrl","pDur"] { print(x, send(p, "core", "getd", spec(x, in: t))) }
        let art = NSAppleEventDescriptor.record()
        art.setDescriptor(.init(typeCode: code("cArt")), forKeyword: code("want"))
        art.setDescriptor(.init(enumCode: code("indx")), forKeyword: code("form"))
        art.setDescriptor(.init(int32: 1), forKeyword: code("seld"))
        art.setDescriptor(t, forKeyword: code("from"))
        for x in ["pPCT","pRaw"] { print(x, send(p, "core", "getd", spec(x, in: art.coerce(toDescriptorType: code("obj "))!))) }
        done.signal()
    }
    done.wait()
    if CommandLine.arguments.contains("next") {
        let m = id == "com.apple.Music"
        for c in m ? ["Next","PlPs","Prev"] : ["Next","PlPs","Prev"] {
            print(c, send(p, m ? "hook" : "spfy", c)); sleep(2)
            print(" state", send(p, "core", "getd", spec("pPlS"))); print(" name", send(p, "core", "getd", spec("pnam", in: spec("pTrk"))))
        }
    }
}
