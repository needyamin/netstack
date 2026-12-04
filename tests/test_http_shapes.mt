// test_http_shapes.mt — HTTP option normalization, response helpers,
// multipart builders and the cookie jar. No live requests are made:
// every network-touching call is exercised only with inputs that fail
// validation before any I/O.
import "src/http" as http;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn synth_resp(status: int, hdrs: map, body: string) -> map {
    return map(
        "method", "GET",
        "url", "https://example.com/",
        "status", status,
        "headers", hdrs,
        "body", body,
        "body_bytes", null,
        "duration_ms", 5,
        "engine", "native"
    );
}

/// Count parts whose name matches.
fn core_len_named(parts: list, name: string) -> int {
    let n = 0;
    for p in parts {
        if type_of(p) == "map" and p.has("name") and string(p["name"]) == name {
            n += 1;
        }
    }
    return n;
}

fn main() {
    // default options shape
    let d = http.default_opts();
    check(d["follow_redirects"] == true, "opts follow_redirects default");
    check(int(d["max_redirects"]) == 8, "opts max_redirects default");
    check(int(d["timeout_ms"]) == 0, "opts timeout_ms default");
    check(int(d["retries"]) == 0, "opts retries default");
    check(int(d["retry_delay_ms"]) == 400, "opts retry_delay_ms default");
    check(type_of(d["retry_statuses"]) == "list" and len(d["retry_statuses"]) == 5, "opts retry_statuses default list");
    check(string(d["proxy"]) == "" and string(d["curl_path"]) == "", "opts proxy/curl_path default");
    check(ns.http_default_opts().has("retries"), "facade http_default_opts");

    // request validation errors (fire before any I/O)
    check(http.request("BREW", "https://example.com/").is_err(), "request rejects unknown method");
    check(http.request("GET", "not-a-url").is_err(), "request rejects non-URL");
    check(http.request("GET", "ftp://example.com/f").is_err(), "request rejects non-http scheme");
    check(http.request("GET", "https://example.com/", null, null, "not-a-map").is_err(), "request rejects non-map opts");
    check(http.get("bad").is_err(), "get invalid URL errs");
    check(http.post_json("bad", map()).is_err(), "post_json invalid URL errs");
    check(ns.request("NOPE", "https://example.com/").is_err(), "facade request validation");

    // response helpers on synthetic responses
    check(http.ok_status(synth_resp(200, map(), "")), "ok_status 200");
    check(http.ok_status(synth_resp(204, map(), "")), "ok_status 204");
    check(http.ok_status(synth_resp(404, map(), "")) == false, "ok_status 404 false");
    check(http.status_family(100) == "1xx", "status_family 1xx");
    check(http.status_family(204) == "2xx", "status_family 2xx");
    check(http.status_family(302) == "3xx", "status_family 3xx");
    check(http.status_family(404) == "4xx", "status_family 4xx");
    check(http.status_family(503) == "5xx", "status_family 5xx");
    check(http.status_family(600) == "???", "status_family out of range");
    check(ns.status_family(500) == "5xx", "facade status_family");

    // header lookup is case-insensitive on response keys already lower-cased
    // by normalize_response (headers maps hold lower-cased keys by contract)
    let resp = synth_resp(200, map("content-type", "application/json", "x-trace", "abc"), "{}");
    check(http.header(resp, "content-type") == "application/json", "header lookup");
    check(http.header(resp, "X-TRACE") == "abc", "header lookup case-insensitive");
    check(http.header(resp, "missing") == "", "header missing is empty");
    check(ns.response_header(resp, "x-trace") == "abc", "facade response_header");

    // multipart build (inline data only, no disk reads)
    let mp = http.build_multipart(map("field", "v"), list(map("name", "file1", "data", "hello", "filename", "a.txt")));
    check(mp.is_ok(), "build_multipart ok");
    let m = mp.unwrap();
    check(string(m["boundary"]).starts_with("netstack-"), "multipart boundary prefix");
    check(string(m["content_type"]).starts_with("multipart/form-data; boundary="), "multipart content type");
    check(m["body"] != null, "multipart body present");

    // multipart validation errors
    check(http.build_multipart(null, list(map("data", "x"))).is_err(), "multipart file part needs name");
    check(http.build_multipart(null, list(map("name", "f"))).is_err(), "multipart file part needs path or data");
    check(http.build_multipart(null, list(map("name", "f", "path", "Z:/definitely/missing/file.bin"))).is_err(), "multipart bad path errs");

    // multipart parse round trip
    let parsed = http.parse_multipart(m["body"], string(m["content_type"]));
    check(parsed.is_ok(), "parse_multipart ok");
    let parts = parsed.unwrap();
    check(len(parts) == 2, "parse_multipart part count");
    check(core_len_named(parts, "file1") == 1, "parse_multipart file part named");
    let roundtrip_body = ns.build_multipart(map("a", "1"), list(map("name", "n", "data", "z")));
    check(roundtrip_body.is_ok() and ns.parse_multipart(roundtrip_body.unwrap()["body"], string(roundtrip_body.unwrap()["content_type"])).is_ok(), "facade multipart roundtrip");

    // cookie jar
    let jar = http.new_cookie_jar();
    check(len(jar) == 0, "cookie jar starts empty");

    let setc = "a=1; Path=/; Expires=Wed, 21 Oct 2025 07:28:00 GMT, b=2";
    let cookie_resp = synth_resp(200, map("set-cookie", setc), "");
    let stored = http.store_cookies(jar, "https://example.com/page", cookie_resp);
    check(stored.is_ok() and int(stored.unwrap()) == 2, "store_cookies splits header");
    let ck = http.cookie_header(jar, "https://example.com/other");
    check(ck.contains("a=1") and ck.contains("b=2"), "cookie_header joins cookies");
    check(http.cookie_header(jar, "https://other.example.com/") == "", "cookie_header scoped by host");
    check(http.cookie_header(jar, "not-a-url") == "", "cookie_header without host is empty");

    // Domain attribute pointing elsewhere is not honored
    let jar2 = http.new_cookie_jar();
    let foreign = synth_resp(200, map("set-cookie", "sid=9; Domain=elsewhere.com"), "");
    let stored2 = http.store_cookies(jar2, "https://example.com/", foreign);
    check(int(stored2.unwrap()) == 0, "store_cookies rejects foreign domain");
    check(len(jar2) == 0, "foreign domain stored nothing");

    // malformed cookie segments are skipped, valid ones kept
    let jar3 = http.new_cookie_jar();
    let mixed = synth_resp(200, map("set-cookie", "good=1, no-equals, =bad, also=2"), "");
    let stored3 = http.store_cookies(jar3, "https://example.com/", mixed);
    check(int(stored3.unwrap()) == 2, "store_cookies skips malformed segments");

    // facade cookie helpers
    let jar4 = ns.new_cookie_jar();
    ns.store_cookies(jar4, "https://example.com/", synth_resp(200, map("set-cookie", "k=v"), ""));
    check(ns.cookie_header(jar4, "https://example.com/") == "k=v", "facade cookie roundtrip");

    println("test_http_shapes: ok");
}
