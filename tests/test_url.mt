// test_url.mt — hardware-independent checks for URL parsing and encoding.
import "src/url" as urlx;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn main() {
    // parse: full URL
    let p = urlx.parse("https://User:Pass@Example.com:8443/path/page?q=1&x=2#frag");
    check(p.is_ok(), "parse full URL ok");
    let m = p.unwrap();
    check(string(m["scheme"]) == "https", "parse scheme");
    check(string(m["userinfo"]) == "User:Pass", "parse userinfo");
    check(string(m["host"]) == "example.com", "parse host lowercased");
    check(int(m["port"]) == 8443, "parse explicit port");
    check(string(m["path"]) == "/path/page", "parse path");
    check(string(m["query"]) == "q=1&x=2", "parse query");
    check(string(m["fragment"]) == "frag", "parse fragment");

    // parse: default port, empty path
    let p2 = urlx.parse("http://example.com").unwrap();
    check(int(p2["port"]) == 0, "parse implicit port is 0");
    check(string(p2["path"]) == "/", "parse default path");

    // parse: IPv6 host keeps brackets
    let p3 = urlx.parse("http://[::1]:9000/x").unwrap();
    check(string(p3["host"]) == "[::1]", "parse IPv6 bracket host");
    check(int(p3["port"]) == 9000, "parse IPv6 port");

    // parse: invalid inputs
    check(urlx.parse("").is_err(), "parse empty errs");
    check(urlx.parse("   ").is_err(), "parse blank errs");
    check(urlx.parse("example.com/x").is_err(), "parse no scheme errs");
    check(urlx.parse("ftp://example.com").is_err(), "parse ftp scheme errs");
    check(urlx.parse("http://").is_err(), "parse no host errs");
    check(urlx.parse("http://example.com:abc").is_err(), "parse bad port errs");
    check(urlx.parse("http://[::1").is_err(), "parse unclosed bracket errs");

    // predicates
    check(urlx.is_http_url("http://a.com/") and urlx.is_http_url("https://a.com/"), "is_http_url");
    check(urlx.is_http_url("notaurl") == false, "is_http_url rejects garbage");
    check(urlx.is_https_url("https://a.com/"), "is_https_url true");
    check(urlx.is_https_url("http://a.com/") == false, "is_https_url false for http");

    // percent-encoding
    check(urlx.encode_component("x y/z") == "x%20y%2Fz", "encode_component escapes space and slash");
    check(urlx.decode_component("hello%20world") == "hello world", "decode_component");
    check(urlx.decode_component(urlx.encode_component("a:b&c=d")) == "a:b&c=d", "encode/decode roundtrip");
    let path_enc = urlx.encode_path("docs/a b.pdf");
    check(path_enc.contains("/") and not path_enc.contains(" "), "encode_path keeps slashes");
    check(urlx.decode_component(path_enc) == "docs/a b.pdf", "encode_path roundtrip");
    check(urlx.encode_path("") == "", "encode_path empty");

    // query maps
    let qs = urlx.encode_query(map("a", "x y", "b", "2"));
    let qm = urlx.parse_query(qs);
    check(string(qm["a"]) == "x y" and string(qm["b"]) == "2", "query encode/parse roundtrip");
    check(string(urlx.parse_query("a=1&b=2&c")["c"]) == "", "parse_query bare key");
    check(len(urlx.parse_query("")) == 0, "parse_query empty");
    check(urlx.form_encode(map("k", "v")) == urlx.encode_query(map("k", "v")), "form_encode alias");

    // build
    let built = urlx.build("https://api.example.com/v1", "/users", map("page", 2));
    check(built.is_ok() and string(built.unwrap()) == "https://api.example.com/users?page=2", "build path+params");
    let built2 = urlx.build("https://api.example.com/v1/base", "", null);
    check(string(built2.unwrap()) == "https://api.example.com/v1/base", "build empty path keeps base");
    check(urlx.build("not a url").is_err(), "build invalid base errs");

    // resolve / join
    check(string(urlx.resolve("https://a.com/x/y", "https://b.com/z").unwrap()) == "https://b.com/z", "resolve absolute passthrough");
    check(string(urlx.resolve("https://a.com/x/y", "//b.com/z").unwrap()) == "https://b.com/z", "resolve scheme-relative");
    check(string(urlx.resolve("https://a.com/x/y?q=1", "/abs").unwrap()) == "https://a.com/abs", "resolve root-relative drops query");
    check(string(urlx.resolve("https://a.com/x/y", "?q=2").unwrap()) == "https://a.com/x/y?q=2", "resolve query-only");
    check(string(urlx.resolve("https://a.com/x/y", "#frag").unwrap()) == "https://a.com/x/y#frag", "resolve fragment-only");
    check(string(urlx.resolve("https://a.com/x/y", "img/a.png").unwrap()) == "https://a.com/x/img/a.png", "resolve relative against base dir");
    check(string(ns.url_join("https://a.com/x/y", "img/a.png").unwrap()) == "https://a.com/x/img/a.png", "facade url_join");
    check(urlx.resolve("https://a.com", "").is_err(), "resolve empty rel errs");

    // normalize
    check(string(urlx.normalize("HTTPS://EXAMPLE.com:443").unwrap()) == "https://example.com/", "normalize drops default port");
    check(string(urlx.normalize("http://example.com:8080/a").unwrap()) == "http://example.com:8080/a", "normalize keeps custom port");
    check(urlx.normalize("bad").is_err(), "normalize invalid errs");

    // component accessors
    check(urlx.scheme_of("https://a.com/") == "https", "scheme_of");
    check(urlx.scheme_of("nope") == "", "scheme_of invalid is empty");
    check(urlx.host_of("http://EXAMPLE.com/x") == "example.com", "host_of lowercases");
    check(urlx.port_of("http://a.com:81") == 81, "port_of explicit");
    check(urlx.port_of("http://a.com") == 0, "port_of implicit is 0");
    check(urlx.port_of("bad") == -1, "port_of invalid is -1");
    check(urlx.effective_port("https://a.com") == 443, "effective_port https default");
    check(urlx.effective_port("http://a.com:8081") == 8081, "effective_port explicit");
    check(urlx.path_of("https://a.com") == "/", "path_of default slash");
    check(urlx.path_of("bad") == "", "path_of invalid is empty");
    check(urlx.origin("https://a.com:8443/p") == "https://a.com:8443", "origin with port");
    check(urlx.origin("https://a.com/p") == "https://a.com", "origin without port");

    // query params on URLs
    check(urlx.get_param("https://a.com/?a=hello%20world", "a") == "hello world", "get_param decoded");
    check(urlx.get_param("https://a.com/", "missing") == "", "get_param missing");
    let with_b = urlx.set_param("https://a.com/?a=1", "b", "x y").unwrap();
    check(urlx.get_param(string(with_b), "b") == "x y", "set_param adds");
    check(urlx.get_param(string(with_b), "a") == "1", "set_param keeps existing");
    let removed = urlx.remove_param("https://a.com/?a=1&b=2", "a").unwrap();
    check(urlx.get_param(string(removed), "a") == "" and urlx.get_param(string(removed), "b") == "2", "remove_param drops key");
    check(string(urlx.remove_param("https://a.com/?a=1", "zzz").unwrap()) == "https://a.com/?a=1", "remove_param absent keeps raw");

    // facade shape: lib re-exports URL helpers
    check(ns.is_http_url("https://a.com/"), "facade is_http_url");
    check(ns.url_host("http://EXAMPLE.com/x") == "example.com", "facade url_host");
    check(ns.url_effective_port("https://a.com") == 443, "facade url_effective_port");
    check(ns.url_encode_query(map("k", "v")) == "k=v", "facade url_encode_query");
    let fp = ns.url_parse("https://a.com/p?q=1");
    check(fp.is_ok() and string(fp.unwrap()["path"]) == "/p", "facade url_parse");

    println("test_url: ok");
}
