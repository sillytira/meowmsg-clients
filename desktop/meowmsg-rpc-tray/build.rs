use std::env;
use std::path::Path;

fn main() {
    println!("cargo:rerun-if-changed=../meowmsg-rust/assets/meowmsg.ico");

    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut res = winresource::WindowsResource::new();
        let ico = Path::new("../meowmsg-rust/assets/meowmsg.ico");
        if ico.exists() {
            res.set_icon("../meowmsg-rust/assets/meowmsg.ico");
        }
        res.set("ProductName", "MeowMSG RPC Companion");
        res.set("FileDescription", "MeowMSG System Tray Rich Presence Companion");
        res.set("CompanyName", "MeowMSG");
        res.set("OriginalFilename", "MeowMSG-RPC.exe");
        res.set("InternalName", "meowmsg-rpc-tray");
        res.set("LegalCopyright", "Copyright (c) MeowMSG");
        if let Err(err) = res.compile() {
            panic!("Failed to compile Windows resources: {err}");
        }
    }
}
