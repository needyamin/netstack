// test_auth.mt — hardware-independent checks for auth header builders,
// hashes and the JWT HS256 implementation. No network, no live endpoints.
import "src/auth" as auth;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn is_hex64(s: string) -> bool {
    if len(s) != 64 {
        return false;
    }
    for ch in s.split("") {
        let c = string(ch);
        let low = c.lower();
        let ok_char = (c >= "0" and c <= "9") or (low >= "a" and low <= "f");
        if not ok_char {
            return false;
        }
        if c != low {
            return false;
        }
    }
    return true;
}

fn main() {
    // Basic auth
    check(auth.basic("user", "pass") == "Basic dXNlcjpwYXNz", "basic known vector");
    let bh = auth.basic_header("user", "pass");
    check(bh.has("Authorization") and string(bh["Authorization"]) == "Basic dXNlcjpwYXNz", "basic_header map");

    // Bearer / API key
    let br = auth.bearer("  tok-123  ");
    check(string(br["Authorization"]) == "Bearer tok-123", "bearer trims token");
    let ak = auth.api_key("X-Api-Key", " secret ");
    check(string(ak["X-Api-Key"]) == "secret", "api_key custom header");

    // SHA-256 known vectors (canonical)
    check(auth.sha256_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256 empty vector");
    check(auth.sha256_hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256 abc vector");
    check(is_hex64(auth.sha256_hex("anything")), "sha256 output is 64 lowercase hex chars");

    // HMAC-SHA256 known vector (key first), plus determinism
    let hm = auth.hmac_sha256_hex("key", "The quick brown fox jumps over the lazy dog");
    check(hm == "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8", "hmac known vector");
    check(is_hex64(hm), "hmac output shape");
    check(auth.hmac_sha256_hex("key", "msg") == auth.hmac_sha256_hex("key", "msg"), "hmac deterministic");
    check(auth.hmac_sha256_hex("key", "msg") != auth.hmac_sha256_hex("key2", "msg"), "hmac keyed differently");
    check(auth.hmac_sha256_hex("key", "msg") != auth.sha256_hex("msg"), "hmac differs from plain sha256");

    // Timing-safe comparison
    check(auth.secure_equals("same", "same"), "secure_equals equal");
    check(auth.secure_equals("a", "b") == false, "secure_equals different");
    check(auth.secure_equals("", "") , "secure_equals empty pair");
    check(auth.secure_equals("short", "a-much-longer-value") == false, "secure_equals length mismatch");

    // JWT encode -> decode round trip
    let claims = map("sub", "user-1", "name", "Ada", "admin", true);
    let enc = auth.jwt_encode_hs256(claims, "topsecret", null);
    check(enc.is_ok(), "jwt_encode ok");
    let token = string(enc.unwrap());
    check(token.starts_with("eyJ"), "jwt token is base64url JSON header");

    let dec = auth.jwt_decode(token);
    check(dec.is_ok(), "jwt_decode ok");
    let dm = dec.unwrap();
    check(string(dm["algorithm"]) == "HS256", "jwt_decode algorithm");
    check(string(dm["header"]["typ"]) == "JWT", "jwt_decode header typ");
    check(string(dm["payload"]["sub"]) == "user-1", "jwt_decode payload claims");
    check(len(string(dm["signature"])) > 0, "jwt_decode signature present");
    check(string(dm["signed_part"]) == token.slice(0, token.index_of(".")) + "." +
        string(token.split(".")[1]), "jwt_decode signed part");

    // verify with the right secret
    let vr = auth.jwt_verify_hs256(token, "topsecret", 60);
    check(vr.is_ok(), "jwt_verify valid token");
    let vm = vr.unwrap();
    check(vm["valid"] == true, "jwt_verify valid flag");
    check(string(vm["payload"]["name"]) == "Ada", "jwt_verify payload");

    // wrong secret, empty secret, malformed tokens
    check(auth.jwt_verify_hs256(token, "wrong-secret", 60).is_err(), "jwt_verify wrong secret errs");
    check(auth.jwt_verify_hs256(token, "", 60).is_err(), "jwt_verify empty secret errs");
    check(auth.jwt_decode("not-a-jwt").is_err(), "jwt_decode one part errs");
    check(auth.jwt_decode("a.b.c.d").is_err(), "jwt_decode four parts errs");
    check(auth.jwt_verify_hs256("garbage", "topsecret", 60).is_err(), "jwt_verify malformed errs");

    // unsigned / non-HS256 algorithm is refused
    let unsafe_token = base64_url_encode(json_write(map("alg", "none", "typ", "JWT"))) + "." +
        base64_url_encode("{}") + ".sig";
    check(auth.jwt_verify_hs256(unsafe_token, "topsecret", 60).is_err(), "jwt_verify refuses alg=none");

    // tampered signature
    let tampered = token.slice(0, len(token) - 2) + "xx";
    check(auth.jwt_verify_hs256(tampered, "topsecret", 60).is_err(), "jwt_verify tampered signature errs");

    // expiry / nbf / iat with leeway
    let now_s = int(now_ms() / 1000);
    let expired = string(auth.jwt_encode_hs256(map("sub", "u", "exp", now_s - 3600), "topsecret", null).unwrap());
    check(auth.jwt_verify_hs256(expired, "topsecret", 60).is_err(), "jwt_verify expired token errs");
    check(auth.jwt_verify_hs256(expired, "topsecret", 7200).is_ok(), "jwt_verify leeway rescues expired");
    check(auth.jwt_verify_hs256(expired, "topsecret", 99999).is_ok(), "jwt_verify leeway clamped to 3600 max");

    let future = string(auth.jwt_encode_hs256(map("sub", "u", "nbf", now_s + 3600, "iat", now_s + 3600), "topsecret", null).unwrap());
    check(auth.jwt_verify_hs256(future, "topsecret", 60).is_err(), "jwt_verify future nbf/iat errs");

    // bad claim types are ignored (not fatal) rather than throwing
    let bad_claims = string(auth.jwt_encode_hs256(map("sub", "u", "exp", "not-a-number"), "topsecret", null).unwrap());
    check(auth.jwt_verify_hs256(bad_claims, "topsecret", 60).is_ok(), "jwt_verify ignores non-numeric exp");

    // claims helper (no verification)
    let cl = auth.jwt_claims(token);
    check(cl.is_ok() and string(cl.unwrap()["sub"]) == "user-1", "jwt_claims payload");
    check(auth.jwt_claims("nope").is_err(), "jwt_claims malformed errs");

    // header_extra overrides the default header
    let custom = auth.jwt_encode_hs256(claims, "topsecret", map("kid", "key-7"));
    check(string(auth.jwt_decode(string(custom.unwrap())).unwrap()["header"]["kid"]) == "key-7", "jwt header_extra");

    // OAuth2 client-credentials validation errors (never reaches the network)
    check(auth.oauth2_client_credentials("", "id", "secret").is_err(), "oauth2 empty url errs");
    check(auth.oauth2_client_credentials("  ", "id", "secret").is_err(), "oauth2 blank url errs");
    check(auth.oauth2_client_credentials("https://example.com/token", "", "secret").is_err(), "oauth2 empty client_id errs");
    check(auth.oauth2_client_credentials("https://example.com/token", "id", "").is_err(), "oauth2 empty client_secret errs");

    // facade shape: lib re-exports auth helpers
    check(ns.basic("user", "pass") == "Basic dXNlcjpwYXNz", "facade basic");
    check(string(ns.bearer("t")["Authorization"]) == "Bearer t", "facade bearer");
    check(ns.sha256_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "facade sha256_hex");
    check(auth.jwt_decode(string(ns.jwt_encode_hs256(map("a", 1), "s", null).unwrap())).is_ok(), "facade jwt roundtrip");

    println("test_auth: ok");
}
