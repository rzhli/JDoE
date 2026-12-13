fn main() {
    // Julia's embedded code generator needs exported executable symbols on Linux.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux") {
        println!("cargo:rustc-link-arg=-rdynamic");
    }
}
