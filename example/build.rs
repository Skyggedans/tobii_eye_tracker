fn main() {
    #[cfg(windows)]
    {
        let mut res = winresource::WindowsResource::new();
        res.set_icon("../packaging/icons/tobii-hub.ico");
        res.set("ProductName", "Tobii Hub");
        res.set("FileDescription", "Tobii Hub");
        res.set(
            "LegalCopyright",
            "MIT; the Tobii eye mark is a trademark of Tobii AB",
        );
        res.set("FileVersion", env!("CARGO_PKG_VERSION"));
        res.set("ProductVersion", env!("CARGO_PKG_VERSION"));
        res.compile()
            .expect("failed to compile the Windows resources");
    }
}
