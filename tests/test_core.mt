// test_core.mt — hardware-independent checks for core.mt helpers.
import "src/core" as core;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn main() {
    // field / ifield / bfield
    check(core.field(map(), "missing", "fallback") == "fallback", "field fallback");
    check(core.field(map("a", "hello"), "a", "x") == "hello", "field present");
    check(core.field(map("a", null), "a", "x") == "x", "field null falls back");
    check(core.ifield(map("n", "12"), "n", -1) == 12, "ifield numeric string");
    check(core.ifield(map("n", "bad"), "n", 7) == 7, "ifield bad value");
    check(core.ifield(map(), "n", 3) == 3, "ifield missing key");
    check(core.bfield(map("b", true), "b", false), "bfield bool true");
    check(core.bfield(map("b", "yes"), "b", false), "bfield truthy string");
    check(core.bfield(map("b", "0"), "b", true) == false, "bfield falsy string");
    check(core.bfield(map("b", "meh"), "b", true), "bfield unknown keeps default");
    check(core.bfield(map(), "b", true), "bfield missing key");

    // clamp_int
    check(core.clamp_int(5, 1, 10) == 5, "clamp inside range");
    check(core.clamp_int(-3, 1, 10) == 1, "clamp below range");
    check(core.clamp_int(99, 1, 10) == 10, "clamp above range");

    // non_empty
    let g = core.non_empty("  hello  ", "value");
    check(g.is_ok() and string(g.unwrap()) == "hello", "non_empty trims ok");
    check(core.non_empty("   ", "value").is_err(), "non_empty blank errs");
    check(core.reason(core.non_empty("", "value")) == "value must not be empty", "non_empty message");

    // JSON round trip
    let parsed = core.parse_json("{\"a\": 1, \"b\": \"two\"}", "probe");
    check(parsed.is_ok(), "parse_json valid");
    let doc = parsed.unwrap();
    check(core.ifield(doc, "a", 0) == 1, "parse_json int field");
    check(core.field(doc, "b", "") == "two", "parse_json string field");
    check(core.parse_json("{not json", "probe").is_err(), "parse_json invalid errs");
    check(core.reason(core.parse_json("[", "body")).contains("Invalid JSON"), "parse_json error message");

    let text = core.json_text(map("k", "v", "n", 3));
    let back = core.parse_json(text, "roundtrip").unwrap();
    check(core.field(back, "k", "") == "v" and core.ifield(back, "n", 0) == 3, "json_text roundtrip");

    // hex encode / decode
    check(core.to_hex(list(0, 255, 16)) == "00ff10", "to_hex values");
    check(core.to_hex(list()) == "", "to_hex empty list");
    let hx = core.from_hex("00FF10");
    check(hx.is_ok(), "from_hex uppercase ok");
    check(core.to_hex(hx.unwrap().to_list()) == "00ff10", "hex roundtrip");
    check(core.from_hex("").is_err(), "from_hex empty errs");
    check(core.from_hex("abc").is_err(), "from_hex odd length errs");
    check(core.from_hex("zz").is_err(), "from_hex invalid char errs");

    // merge / list_contains
    let merged = core.merge(map("a", 1, "b", 1), map("b", 2, "c", 3));
    check(core.ifield(merged, "a", 0) == 1, "merge keeps base");
    check(core.ifield(merged, "b", 0) == 2, "merge extra wins");
    check(core.ifield(merged, "c", 0) == 3, "merge adds new");
    check(core.list_contains(list(429, 500, 503), "503"), "list_contains hit");
    check(core.list_contains(list(429, 500), "404") == false, "list_contains miss");

    // join_errors / preview
    check(core.join_errors("a", "b") == "a; b", "join_errors both");
    check(core.join_errors("", "b") == "b", "join_errors left empty");
    check(core.join_errors("a", "") == "a", "join_errors right empty");
    check(core.join_errors("", "") == "", "join_errors both empty");
    check(core.preview("short", 200) == "short", "preview short passthrough");
    let long = core.preview("abcdefghij", 4);
    check(long == "abcd...", "preview truncates with ellipsis");

    // facade shape: lib re-exports the core helpers
    check(ns.clamp_int(50, 0, 10) == 10, "facade clamp_int");
    check(ns.is_fail(err("x")) and ns.reason(err("x")) == "x", "facade is_fail/reason");
    check(ns.field(map(), "k", "d") == "d", "facade field");
    check(ns.merge(map("a", 1), map()).has("a"), "facade merge");
    check(ns.to_hex(list(9)) == "09", "facade to_hex");
    check(ns.reason(ns.from_hex("0x")) != "", "facade from_hex rejects bad input");

    println("test_core: ok");
}
