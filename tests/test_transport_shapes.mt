// test_transport_shapes.mt — TCP/UDP/WebSocket transport shape checks:
// option resolution, address helpers, handle metadata and safe
// invalid-input handling. No socket is ever opened: every network
// operation is exercised only with inputs that fail validation before
// any I/O, or with closed/fake handles.
import "src/transport" as tp;
import "src/ws" as wsm;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn fake_tcp(role: string, open: bool) -> map {
    return map(
        "kind", "tcp",
        "role", role,
        "sock", 0,
        "host", "example.com",
        "port", 80,
        "addr", "example.com:80",
        "local_addr", "127.0.0.1:50000",
        "timeout_ms", 30000,
        "open", open,
        "rbuf", ""
    );
}

fn fake_udp(open: bool) -> map {
    return map(
        "kind", "udp",
        "sock", 0,
        "host", "127.0.0.1",
        "port", 5353,
        "addr", "127.0.0.1:5353",
        "local_addr", "127.0.0.1:5353",
        "open", open
    );
}

fn main() {
    // option resolution
    check(tp.resolve_timeout(null, 5000) == 5000, "resolve_timeout null opts");
    check(tp.resolve_timeout(map("timeout_ms", 2500), 5000) == 2500, "resolve_timeout explicit");
    check(tp.resolve_timeout(map("timeout_ms", 0), 5000) == 1, "resolve_timeout clamps zero");
    check(tp.resolve_timeout(map("timeout_ms", -7), 5000) == 1, "resolve_timeout clamps negative");
    check(tp.resolve_timeout(map("timeout_ms", "bad"), 5000) == 5000, "resolve_timeout bad value");
    check(tp.resolve_max(null, 4096) == 4096, "resolve_max null opts");
    check(tp.resolve_max(map("max_bytes", 100), 4096) == 100, "resolve_max explicit");
    check(tp.resolve_max(map("max_bytes", 0), 4096) == 1, "resolve_max clamps zero");
    check(ns.resolve_timeout(map("timeout_ms", 10), 1) == 10, "facade resolve_timeout");

    // address formatting / parsing
    check(tp.format_addr("example.com", 80) == "example.com:80", "format_addr host");
    check(tp.format_addr("::1", 8080) == "[::1]:8080", "format_addr wraps bare IPv6");
    check(tp.format_addr("[::1]", 80) == "[::1]:80", "format_addr keeps bracketed IPv6");
    check(ns.format_addr("a", 1) == "a:1", "facade format_addr");

    let sp = tp.split_addr("host.example.com:443");
    check(sp.is_ok() and string(sp.unwrap()["host"]) == "host.example.com" and int(sp.unwrap()["port"]) == 443, "split_addr host:port");
    let sp6 = tp.split_addr("[2001:db8::1]:9000");
    check(sp6.is_ok() and string(sp6.unwrap()["host"]) == "2001:db8::1" and int(sp6.unwrap()["port"]) == 9000, "split_addr [v6]:port");
    check(tp.split_addr("").is_err(), "split_addr empty errs");
    check(tp.split_addr("no-port-here").is_err(), "split_addr without colon errs");
    check(tp.split_addr("a:b:c").is_err(), "split_addr bare IPv6 errs");
    check(tp.split_addr("host:abc").is_err(), "split_addr bad port errs");
    check(tp.split_addr("[::1").is_err(), "split_addr unterminated bracket errs");
    check(tp.split_addr("[::1]").is_err(), "split_addr bracket without port errs");
    let fac = ns.split_addr("h:1");
    check(fac.is_ok() and int(fac.unwrap()["port"]) == 1, "facade split_addr");

    // port validation
    check(tp.is_valid_port(1) and tp.is_valid_port(65535), "is_valid_port range");
    check(not tp.is_valid_port(0), "is_valid_port rejects 0");
    check(not tp.is_valid_port(65536) and not tp.is_valid_port(-1), "is_valid_port rejects out of range");
    check(tp.is_valid_bind_port(0), "is_valid_bind_port allows 0");
    check(not tp.is_valid_bind_port(70000), "is_valid_bind_port rejects 70000");
    check(ns.is_valid_port(80), "facade is_valid_port");

    // connect / listen validation (fails before any socket call)
    check(tp.connect("", 80, map()).is_err(), "connect empty host errs");
    check(tp.connect("  ", 80, map()).is_err(), "connect blank host errs");
    check(tp.connect("example.com", 0, map()).is_err(), "connect port 0 errs");
    check(tp.connect("example.com", 70000, map()).is_err(), "connect port too big errs");
    check(tp.connect_addr("no-colon", map()).is_err(), "connect_addr bad addr errs");
    check(tp.connect_addr("", map()).is_err(), "connect_addr empty errs");
    check(tp.listen("", 0, map()).is_err(), "listen empty host errs");
    check(tp.listen("0.0.0.0", 70000, map()).is_err(), "listen port too big errs");
    check(tp.listen_addr("bad", map()).is_err(), "listen_addr bad addr errs");
    check(ns.tp_connect("", 80, map()).is_err(), "facade tp_connect validation");

    // accept guards
    check(tp.accept(null, map()).is_err(), "accept null errs");
    check(tp.accept(fake_tcp("client", true), map()).is_err(), "accept rejects client handle");
    check(tp.accept(fake_tcp("listener", false), map()).is_err(), "accept closed listener errs");
    check(tp.accept(fake_udp(true), map()).is_err(), "accept rejects udp handle");
    check(tp.accept_timeout(fake_tcp("listener", false), 10, map()).is_err(), "accept_timeout closed listener errs");

    // read/write guards
    check(tp.read(fake_tcp("client", false), 100, map()).is_err(), "read closed handle errs");
    check(tp.read(null, 100, map()).is_err(), "read null handle errs");
    check(tp.read(fake_udp(true), 100, map()).is_err(), "read rejects udp handle");
    check(tp.read_exact(fake_tcp("client", false), 4, map()).is_err(), "read_exact closed handle errs");
    check(tp.read_line(fake_tcp("client", false), map()).is_err(), "read_line closed handle errs");
    check(tp.read_until(fake_tcp("client", false), "\n", map()).is_err(), "read_until closed handle errs");
    check(tp.write(fake_tcp("client", false), "x", map()).is_err(), "write closed handle errs");
    check(tp.write(fake_udp(true), "x", map()).is_err(), "write rejects udp handle");
    check(tp.write_bytes(fake_tcp("client", false), "x", map()).is_err(), "write_bytes closed handle errs");

    // timeout / metadata / polling
    check(tp.set_timeout(fake_tcp("client", false), 100).is_err(), "set_timeout closed handle errs");
    check(tp.set_timeout(fake_udp(true), 100).is_err(), "set_timeout rejects udp handle");

    let local_err = tp.local(map("nope", true));
    check(local_err.is_err(), "local rejects handle without kind");
    check(tp.local(fake_tcp("client", false)).is_err(), "local closed handle errs");

    check(tp.peer(fake_tcp("listener", true)).is_err(), "peer rejects listener");
    check(tp.peer(fake_udp(true)).is_err(), "peer rejects udp handle");
    check(tp.peer(null).is_err(), "peer null errs");

    check(tp.is_open(fake_tcp("client", true)), "is_open true for open handle");
    check(tp.is_open(fake_tcp("client", false)) == false, "is_open false for closed handle");
    check(tp.is_open(null) == false, "is_open null false");
    check(ns.tp_is_open(fake_tcp("client", false)) == false, "facade tp_is_open");

    let info = tp.info(fake_tcp("client", true));
    check(info.is_ok(), "info tcp ok");
    let im = info.unwrap();
    check(string(im["kind"]) == "tcp" and string(im["role"]) == "client", "info tcp kind/role");
    check(int(im["port"]) == 80 and im["open"] == true, "info tcp fields");
    let uinfo = tp.info(fake_udp(true));
    check(uinfo.is_ok() and string(uinfo.unwrap()["kind"]) == "udp", "info udp kind");
    check(tp.info(null).is_err(), "info null errs");
    let nsinfo = ns.tp_info(fake_udp(true));
    check(nsinfo.is_ok() and string(nsinfo.unwrap()["addr"]) == "127.0.0.1:5353", "facade tp_info");

    let polled = tp.poll(list(), map());
    check(polled.is_ok() and len(polled.unwrap()["readable"]) == 0 and len(polled.unwrap()["writable"]) == 0, "poll empty list");
    let polled2 = tp.poll(list(fake_tcp("client", false)), map());
    check(polled2.is_ok() and len(polled2.unwrap()["readable"]) == 0, "poll skips closed handles");

    // close guards and idempotency (never touches a real socket)
    check(tp.close(map("nope", true)).is_err(), "close rejects handle without kind");
    check(tp.close(map("kind", "bogus", "open", true)).is_err(), "close rejects unknown kind");
    check(tp.close(fake_tcp("client", false)).is_ok(), "close closed handle idempotent");
    check(ns.tp_close(fake_udp(false)).is_ok(), "facade tp_close idempotent");

    // UDP guards
    check(tp.bind("", 0, map()).is_err(), "bind empty host errs");
    check(tp.bind("127.0.0.1", -1, map()).is_err(), "bind negative port errs");
    check(tp.bind("127.0.0.1", 70000, map()).is_err(), "bind port too big errs");
    check(tp.bind_addr("no-port", map()).is_err(), "bind_addr bad addr errs");
    check(tp.send(fake_udp(false), "127.0.0.1:9", "x", map()).is_err(), "send closed handle errs");
    check(tp.send(fake_tcp("client", true), "127.0.0.1:9", "x", map()).is_err(), "send rejects tcp handle");
    check(tp.send(fake_udp(true), "no-port", "x", map()).is_err(), "send bad addr errs");
    check(tp.send_parts(fake_udp(true), "h", 0, "x", map()).is_err(), "send_parts invalid port errs");
    check(tp.recv(fake_udp(false), 512, map()).is_err(), "recv closed handle errs");
    check(tp.recv(fake_tcp("client", true), 512, map()).is_err(), "recv rejects tcp handle");
    check(tp.broadcast(fake_tcp("client", true), true).is_err(), "broadcast rejects tcp handle");
    check(ns.tp_send(fake_udp(false), "127.0.0.1:9", "x", map()).is_err(), "facade tp_send closed errs");

    // bytes_to_string facade passthrough
    check(ns.bytes_to_string("text") == "text", "facade bytes_to_string text");

    // ---------------------------------------------------------------------------
    // WebSocket shapes
    // ---------------------------------------------------------------------------
    check(wsm.open("http://example.com/feed", map()).is_err(), "ws open rejects http scheme");
    check(wsm.open("ws://", map()).is_err(), "ws open rejects empty host");
    check(wsm.open("ws://host:notaport", map()).is_err(), "ws open rejects bad port");
    check(ns.ws_open("ftp://x", map()).is_err(), "facade ws_open rejects bad scheme");

    check(wsm.is_open(null) == false, "ws is_open null false");
    check(wsm.close(map("kind", "tcp")).is_err(), "ws close rejects non-ws handle");
    check(wsm.info(map("kind", "tcp")).is_err(), "ws info rejects non-ws handle");
    check(wsm.send(map("kind", "tcp"), "x", map()).is_err(), "ws send rejects non-ws handle");
    check(wsm.recv(map("kind", "tcp"), map()).is_err(), "ws recv rejects non-ws handle");

    let fake_ws = map(
        "kind", "ws", "sock", 0, "url", "ws://example.com/feed",
        "scheme", "ws", "host", "example.com", "port", 80, "path", "/feed",
        "timeout_ms", 30000, "open", false
    );
    check(wsm.is_open(fake_ws) == false, "ws is_open closed handle");
    check(wsm.close(fake_ws).is_ok(), "ws close closed handle idempotent");
    check(wsm.send(fake_ws, "x", map()).is_err(), "ws send closed handle errs");
    check(wsm.recv(fake_ws, map()).is_err(), "ws recv closed handle errs");
    check(wsm.text(fake_ws, map()).is_err(), "ws text closed handle errs");
    check(wsm.binary(fake_ws, map()).is_err(), "ws binary closed handle errs");
    check(wsm.recv_raw(fake_ws).is_err(), "ws recv_raw closed handle errs");

    let open_fake_ws = map(
        "kind", "ws", "sock", 0, "url", "wss://example.com/ws",
        "scheme", "wss", "host", "example.com", "port", 443, "path", "/ws",
        "timeout_ms", 5000, "open", true
    );
    let wsinfo = wsm.info(open_fake_ws);
    check(wsinfo.is_ok(), "ws info ok");
    let wsmeta = wsinfo.unwrap();
    check(string(wsmeta["kind"]) == "ws" and string(wsmeta["scheme"]) == "wss", "ws info kind/scheme");
    check(int(wsmeta["port"]) == 443 and string(wsmeta["path"]) == "/ws", "ws info port/path");
    check(ns.ws_is_open(open_fake_ws), "facade ws_is_open");
    let nsmeta = ns.ws_info(open_fake_ws);
    check(nsmeta.is_ok() and int(nsmeta.unwrap()["timeout_ms"]) == 5000, "facade ws_info");

    println("test_transport_shapes: ok");
}
