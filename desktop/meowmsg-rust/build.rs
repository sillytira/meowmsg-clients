use std::env;
use std::path::Path;

fn main() {
    println!("cargo:rerun-if-changed=assets/meowmsg.ico");

    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut res = winresource::WindowsResource::new();
        if Path::new("assets/meowmsg.ico").exists() {
            res.set_icon("assets/meowmsg.ico");
        }
        res.set("ProductName", "MeowMSG");
        res.set("FileDescription", "MeowMSG Desktop Client");
        res.set("CompanyName", "MeowMSG");
        res.set("OriginalFilename", "MeowMSG.exe");
        res.set("InternalName", "meowmsg-desktop");
        res.set("LegalCopyright", "Copyright (c) MeowMSG");
        res.set_manifest(
            r#"<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="1.0.0.0" processorArchitecture="*" name="MeowMSG.Desktop" type="win32"/>
  <description>MeowMSG Desktop Client</description>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
    </application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true/pm</dpiAware>
      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
    </windowsSettings>
  </application>
</assembly>"#,
        );
        if let Err(err) = res.compile() {
            panic!("Failed to compile Windows resources: {err}");
        }
    }
}
