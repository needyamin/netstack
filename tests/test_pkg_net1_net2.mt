// test_pkg_net1_net2.mt — Verification tests for PKG-NET1 (BUG-40 binary-safe
// TCP reads, ft_rename, ws opts cleanliness) and PKG-NET2 (binary-safe HTTP
// server framing, 206 Partial Content Range streaming, CORS/CORP/PNA headers,
// and concurrent spawn() serve_tcp).
import "src/transport" as tp;
import "src/http" as http;
import "src/file_transfer" as ft;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn make_all_bytes() {
    let b = bytes();
    let i = 0;
    while i < 256 {
        b.push(i);
        i += 1;
    }
    return b;
}

fn test_bug40_binary_tcp_upload() {
    // Send HTTP headers + all 256 raw byte values (0x00..0xFF, including
    // invalid UTF-8 sequences) in a SINGLE TCP write, then read headers with
    // tp_read_until("\r\n\r\n") and body with tp_read_exact(256).
    let payload = make_all_bytes();
    let header_str = "POST /upload HTTP/1.1\r\nHost: localhost\r\nContent-Length: 256\r\n\r\n";
    let wire = bytes_concat(list(bytes(header_str), payload));

    let lr = tp.listen("127.0.0.1", 0, map("timeout_ms", 5000));
    check(lr.is_ok(), "bug40 listen ok");
    let listener = lr.unwrap();
    let bound = string(tp.local(listener).unwrap()["addr"]);
    let sp = tp.split_addr(bound).unwrap();
    let port = int(sp["port"]);

    let client_task = spawn(fn() {
        let cr = tp.connect("127.0.0.1", port, map("timeout_ms", 5000));
        check(cr.is_ok(), "bug40 client connect ok");
        let c = cr.unwrap();
        let wr = tp.write_bytes(c, wire, map("timeout_ms", 5000));
        check(wr.is_ok(), "bug40 client write_bytes ok");
        tp.close(c);
    });

    let ar = tp.accept(listener, map("timeout_ms", 5000));
    check(ar.is_ok(), "bug40 accept ok");
    let srv = ar.unwrap();

    let hdr_r = ns.tp_read_until(srv, "\r\n\r\n", map("timeout_ms", 5000));
    check(hdr_r.is_ok(), "bug40 read_until headers ok");
    let hdr_txt = string(hdr_r.unwrap());
    check(hdr_txt.contains("POST /upload HTTP/1.1"), "bug40 header line intact");
    check(hdr_txt.contains("Content-Length: 256"), "bug40 content-length intact");

    let body_r = ns.tp_read_exact_buffered(srv, 256, map("timeout_ms", 5000));
    check(body_r.is_ok(), "bug40 read_exact body ok");
    let got = body_r.unwrap()["data"];
    check(len(got) == 256, "bug40 body length 256");

    let i = 0;
    while i < 256 {
        check(got.get(i) == i, "bug40 byte " + string(i) + " preserved losslessly");
        i += 1;
    }

    tp.close(srv);
    tp.close(listener);
    client_task.join();
}

fn test_ft_rename_validation() {
    check(ft.rename("", "/new.txt").is_err(), "ft_rename empty target errs");
    check(ft.rename("http://example.com/a", "/b").is_err(), "ft_rename http scheme errs");
    check(ft.rename("ftp://example.com/", "/new.txt").is_err(), "ft_rename root source errs");
    check(ft.rename("ftp://example.com/a.txt", "/").is_err(), "ft_rename root dest errs");
    check(ft.rename("ftp://example.com/a.txt", "relative.txt").is_err(), "ft_rename relative dest errs");
    check(ft.rename("ftp://example.com/a.txt", "/a.txt").is_err(), "ft_rename identical paths errs");
    check(ft.rename("sftp://user@example.com/a.txt", "/bad\"quote.txt").is_err(), "ft_rename quote injection errs");
    check(ft.rename("ftp://example.com/a.txt", "/bad\r\nRNTO /x").is_err(), "ft_rename CRLF injection errs");
    check(ns.ft_rename("ftp://example.com/a.txt", "/a.txt").is_err(), "facade ft_rename validation");
}

fn test_http_range_and_framing_shapes() {
    // Multi-byte UTF-8 Content-Length uses byte length, not character count.
    let utf8_body = "héllo";
    let built = http.build_response_bytes(200, map("Content-Type", "text/plain; charset=utf-8"), utf8_body, map("cors", true));
    check(built.is_ok(), "build_response_bytes ok");
    let frame_str = built.unwrap().utf8();
    check(frame_str.starts_with("HTTP/1.1 200 OK\r\n"), "status line 200 OK");
    check(frame_str.contains("Content-Length: 6\r\n"), "Content-Length uses UTF-8 byte length (6, not 5)");
    check(frame_str.contains("Access-Control-Allow-Origin: *\r\n"), "CORS header present");
    check(frame_str.contains("Cross-Origin-Resource-Policy: cross-origin\r\n"), "CORP header present");
    check(frame_str.contains("Access-Control-Allow-Private-Network: true\r\n"), "PNA header present");

    // Range parsing shapes
    let r1 = http.parse_range_header("bytes=0-9", 100);
    check(r1.is_ok() and int(r1.unwrap()["start"]) == 0 and int(r1.unwrap()["end"]) == 9 and int(r1.unwrap()["length"]) == 10, "range 0-9");
    let r2 = http.parse_range_header("bytes=90-", 100);
    check(r2.is_ok() and int(r2.unwrap()["start"]) == 90 and int(r2.unwrap()["end"]) == 99 and int(r2.unwrap()["length"]) == 10, "range open end");
    let r3 = http.parse_range_header("bytes=-15", 100);
    check(r3.is_ok() and int(r3.unwrap()["start"]) == 85 and int(r3.unwrap()["end"]) == 99 and int(r3.unwrap()["length"]) == 15, "range suffix");
    let r4 = http.parse_range_header("bytes=50-999", 100);
    check(r4.is_ok() and int(r4.unwrap()["end"]) == 99, "range clamps end to total-1");
    check(http.parse_range_header("bytes=100-105", 100).is_err(), "range start >= total errs");
    check(http.parse_range_header("bytes=20-10", 100).is_err(), "range end < start errs");
    check(http.parse_range_header("items=0-5", 100).is_err(), "range non-bytes unit errs");
    check(ns.http_parse_range_header("bytes=0-3", 10).is_ok(), "facade http_parse_range_header");
}

fn test_http_serve_tcp_range_streaming() {
    let payload = make_all_bytes();
    let ch = channel(1);

    let srv_task = spawn(fn() {
        let res = ns.http_serve_tcp("127.0.0.1", 0, fn(conn, req) {
            let hdrs = req["headers"];
            let rh = "";
            if hdrs.has("range") {
                rh = string(hdrs["range"]);
            }
            ns.http_serve_bytes_range(conn, payload, "application/octet-stream", rh, map("cors", true));
        }, map(
            "max_requests", 3,
            "accept_timeout_ms", 2000,
            "timeout_ms", 5000,
            "on_listen", fn(info) { ch.send(string(info["addr"])); }
        ));
        check(res.is_ok(), "serve_tcp completed cleanly");
        check(int(res.unwrap()["served"]) == 3, "serve_tcp served 3 requests");
    });

    let addr = string(ch.recv());
    let base_url = "http://" + addr + "/bin";

    // 1. 206 Partial Content (bytes 10..29)
    let r_part = http.get(base_url, map("Range", "bytes=10-29"));
    check(r_part.is_ok(), "206 GET ok");
    let p = r_part.unwrap();
    check(int(p["status"]) == 206, "206 status code");
    check(http.header(p, "accept-ranges") == "bytes", "206 Accept-Ranges: bytes");
    check(http.header(p, "content-range") == "bytes 10-29/256", "206 Content-Range exact");
    check(http.header(p, "access-control-allow-origin") == "*", "206 CORS origin");
    check(http.header(p, "cross-origin-resource-policy") == "cross-origin", "206 CORP header");
    check(http.header(p, "access-control-allow-private-network") == "true", "206 PNA header");
    let pbytes = p["body_bytes"];
    check(len(pbytes) == 20, "206 body_bytes len == 20");
    let k = 0;
    while k < 20 {
        check(pbytes.get(k) == 10 + k, "206 byte " + string(k) + " exact");
        k += 1;
    }

    // 2. 416 Range Not Satisfiable
    let r_416 = http.get(base_url, map("Range", "bytes=999-1000"));
    check(r_416.is_ok(), "416 GET ok");
    let e416 = r_416.unwrap();
    check(int(e416["status"]) == 416, "416 status code");
    check(http.header(e416, "content-range") == "bytes */256", "416 Content-Range */256");

    // 3. 200 Full binary download (all 256 bytes)
    let r_full = http.get(base_url);
    check(r_full.is_ok(), "200 GET ok");
    let full = r_full.unwrap();
    check(int(full["status"]) == 200, "200 status code");
    let fbytes = full["body_bytes"];
    check(len(fbytes) == 256, "200 body_bytes len == 256");
    let m = 0;
    while m < 256 {
        check(fbytes.get(m) == m, "200 byte " + string(m) + " exact");
        m += 1;
    }

    srv_task.join();
}

fn main() {
    test_bug40_binary_tcp_upload();
    test_ft_rename_validation();
    test_http_range_and_framing_shapes();
    test_http_serve_tcp_range_streaming();
    println("test_pkg_net1_net2: ok");
}
