// test_file_transfer_shapes.mt — FTP/FTPS/SFTP shape checks: input
// validation, target URL parsing, option normalization, engine
// resolution and safe invalid-input handling. No transfer is ever
// started: every operation is exercised only with inputs that fail
// validation before any tool is invoked.
import "src/file_transfer" as ft;
import "src/lib" as ns;

fn check(cond: bool, msg: string) {
    if not cond {
        throw "FAIL: " + msg;
    }
}

fn main() {
    // default options shape
    let d = ft.default_opts();
    check(int(d["port"]) == 0, "ft opts default port 0 (scheme default)");
    check(string(d["user"]) == "" and string(d["password"]) == "", "ft opts default anonymous");
    check(string(d["engine"]) == "auto", "ft opts default engine");
    check(d["insecure"] == false and d["ssl"] == false and d["active_mode"] == false, "ft opts default flags");
    check(string(d["curl_path"]) == "" and string(d["sftp_path"]) == "", "ft opts default paths");
    check(ns.ft_default_opts().has("timeout_ms"), "facade ft_default_opts");

    // validate_host
    check(ft.validate_host("example.com").is_ok(), "validate_host plain");
    check(string(ft.validate_host("  example.com  ").unwrap()) == "example.com", "validate_host trims");
    check(ft.validate_host("[::1]").is_ok(), "validate_host bracketed IPv6");
    check(ft.validate_host("").is_err(), "validate_host empty errs");
    check(ft.validate_host("bad:host").is_err(), "validate_host bare colon errs");
    check(ft.validate_host("bad host").is_err(), "validate_host space errs");
    check(ft.validate_host("h;st").is_err(), "validate_host semicolon errs");
    let long_host = "";
    let i = 0;
    while i < 256 {
        long_host = long_host + "a";
        i += 1;
    }
    check(ft.validate_host(long_host).is_err(), "validate_host too long errs");

    // validate_port
    check(ft.validate_port(0).is_ok(), "validate_port 0 means scheme default");
    check(ft.validate_port(1).is_ok() and ft.validate_port(65535).is_ok(), "validate_port range");
    check(ft.validate_port(-1).is_err() and ft.validate_port(65536).is_err(), "validate_port out of range errs");

    // validate_user / validate_password
    check(ft.validate_user("").is_ok(), "validate_user empty allowed (anonymous)");
    check(string(ft.validate_user("  anon  ").unwrap()) == "anon", "validate_user trims");
    check(ft.validate_user("user:pass").is_err(), "validate_user colon errs");
    check(ft.validate_user("a\nb").is_err(), "validate_user control char errs");
    check(ft.validate_password("").is_ok(), "validate_password empty allowed");
    check(ft.validate_password("p@ss w0rd!").is_ok(), "validate_password normal");
    check(ft.validate_password("p\nq").is_err(), "validate_password newline errs");
    check(ft.validate_password("p\tq").is_err(), "validate_password tab errs");

    // validate_remote_path / validate_local_path
    check(string(ft.validate_remote_path("/pub/file.zip").unwrap()) == "/pub/file.zip", "validate_remote_path ok");
    check(ft.validate_remote_path("").is_err(), "validate_remote_path empty errs");
    check(ft.validate_remote_path("relative/path").is_err(), "validate_remote_path relative errs");
    check(ft.validate_remote_path("/a\nb").is_err(), "validate_remote_path control char errs");
    check(ft.validate_local_path("C:/tmp/file.zip").is_ok(), "validate_local_path ok");
    check(ft.validate_local_path("").is_err(), "validate_local_path empty errs");

    // facade validation re-exports
    check(ns.ft_validate_host("example.com").is_ok(), "facade ft_validate_host");
    check(ns.ft_validate_port(70000).is_err(), "facade ft_validate_port");
    check(ns.ft_validate_user("x:y").is_err(), "facade ft_validate_user");
    check(ns.ft_validate_remote_path("nope").is_err(), "facade ft_validate_remote_path");
    check(ns.ft_validate_local_path("a\nb").is_err(), "facade ft_validate_local_path");

    // parse_target: schemes and default ports
    let t_ftp = ft.parse_target("ftp://files.example.com/pub/data.zip").unwrap();
    check(string(t_ftp["scheme"]) == "ftp" and int(t_ftp["port"]) == 21, "parse_target ftp default port");
    check(string(t_ftp["path"]) == "/pub/data.zip", "parse_target path");
    check(int(ft.parse_target("ftps://h/x").unwrap()["port"]) == 990, "parse_target ftps default port");
    check(int(ft.parse_target("sftp://h/x").unwrap()["port"]) == 22, "parse_target sftp default port");
    check(int(ft.parse_target("sftp://h:2222/x").unwrap()["port"]) == 2222, "parse_target explicit port");

    // parse_target: userinfo and IPv6
    let t_auth = ft.parse_target("sftp://user:secret@host.example.com/upload/file.bin").unwrap();
    check(string(t_auth["user"]) == "user" and string(t_auth["password"]) == "secret", "parse_target userinfo");
    let t_user = ft.parse_target("ftp://anon@h/x").unwrap();
    check(string(t_user["user"]) == "anon" and string(t_user["password"]) == "", "parse_target user only");
    let t_v6 = ft.parse_target("sftp://[2001:db8::1]/x").unwrap();
    check(string(t_v6["host"]) == "[2001:db8::1]", "parse_target bracketed IPv6 host");
    check(string(ft.parse_target("ftp://h").unwrap()["path"]) == "/", "parse_target default path");

    // parse_target: invalid inputs
    check(ft.parse_target("").is_err(), "parse_target empty errs");
    check(ft.parse_target("files.example.com").is_err(), "parse_target no scheme errs");
    check(ft.parse_target("http://h/f").is_err(), "parse_target http scheme errs");
    check(ft.parse_target("ftp://").is_err(), "parse_target no host errs");
    check(ft.parse_target("ftp://[::1/x").is_err(), "parse_target unclosed bracket errs");
    check(ft.parse_target("ftp://h:bad/x").is_err(), "parse_target bad port errs");
    check(ft.parse_target("ftp://bad host/x").is_err(), "parse_target host with space errs");
    let fac_parse = ns.ft_parse_target("sftp://u@h:2200/x");
    check(fac_parse.is_ok() and int(fac_parse.unwrap()["port"]) == 2200, "facade ft_parse_target");
    check(ns.ft_parse_target("gopher://h/x").is_err(), "facade ft_parse_target rejects scheme");

    // engine resolution
    check(ft.resolve_curl(map("curl_path", "definitely-not-a-real-binary-xyz")).is_err(), "resolve_curl bad explicit path errs");
    check(string(ft.resolve_curl(map("curl_path", "definitely-not-a-real-binary-xyz")).unwrap_err()).contains("not usable"), "resolve_curl error names the path");
    check(ft.resolve_sftp(map("sftp_path", "C:/openssh/sftp.exe")).is_ok(), "resolve_sftp explicit path trusted");
    let fac_curl = ns.ft_resolve_curl(map("curl_path", "definitely-not-a-real-binary-xyz"));
    check(fac_curl.is_err(), "facade ft_resolve_curl bad path errs");

    // capabilities shape (local tool discovery only, no network)
    let caps = ft.capabilities();
    check(caps.is_ok(), "capabilities ok");
    let cm = caps.unwrap();
    check(type_of(cm["ftp"]) == "bool" and type_of(cm["ftps"]) == "bool", "capabilities ftp/ftps flags");
    check(type_of(cm["sftp_curl"]) == "bool" and type_of(cm["sftp_client"]) == "bool", "capabilities sftp flags");
    check(cm["sftp"] == true or cm["sftp"] == false, "capabilities sftp combined flag");
    let fcaps = ns.ft_capabilities();
    check(fcaps.is_ok() and fcaps.unwrap().has("curl_path"), "facade ft_capabilities");

    // upload validation errors (fire before any tool runs)
    check(ft.upload("not-a-target", "C:/x.zip").is_err(), "upload bad target errs");
    check(ft.upload("ftp://h/f.zip", "  ").is_err(), "upload blank local path errs");
    check(ft.upload("ftp://h/", "C:/x.zip").is_err(), "upload rejects directory target");
    check(ft.upload("ftp://h/f.zip", "C:/x.zip", map("user", "bad:user")).is_err(), "upload invalid user errs");
    check(ft.upload("ftp://h/f.zip", "C:/x.zip", map("password", "a\nb")).is_err(), "upload invalid password errs");
    check(ft.upload("ftp://h/f.zip", "Z:/definitely/missing/file.bin").is_err(), "upload missing local file errs");
    let up_err = string(ft.upload("ftp://h/f.zip", "Z:/definitely/missing/file.bin").unwrap_err());
    check(up_err.contains("Cannot read local file"), "upload missing file names the file");

    // download / delete / mkdir / list_remote validation errors
    check(ft.download("bad-target", "C:/x.zip").is_err(), "download bad target errs");
    check(ft.download("ftp://h/", "C:/x.zip").is_err(), "download rejects directory target");
    check(ft.download("sftp://h/f.zip", "C:/x.zip", map("user", "x:y")).is_err(), "download invalid user errs");
    check(ft.delete("bad-target").is_err(), "delete bad target errs");
    check(ft.delete("ftp://h/").is_err(), "delete rejects directory target");
    check(ft.mkdir("bad-target").is_err(), "mkdir bad target errs");
    check(ft.mkdir("sftp://h/dir", map("user", "x:y")).is_err(), "mkdir invalid user errs");
    check(ft.list_remote("bad-target").is_err(), "list_remote bad target errs");
    check(ft.list_remote("ftp://h:port/x").is_err(), "list_remote bad port errs");
    check(ft.list_remote("ftps://h/dir", map("user", "x:y")).is_err(), "list_remote invalid user errs");
    check(ns.ft_upload("nope", "C:/x.zip").is_err(), "facade ft_upload validation");
    check(ns.ft_download("ftp://h/", "C:/x.zip").is_err(), "facade ft_download validation");
    check(ns.ft_list_remote("nope").is_err(), "facade ft_list_remote validation");
    check(ns.ft_delete("ftp://h/").is_err(), "facade ft_delete validation");
    check(ns.ft_mkdir("nope").is_err(), "facade ft_mkdir validation");

    println("test_file_transfer_shapes: ok");
}
