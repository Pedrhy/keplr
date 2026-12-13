use std::env;
use std::path::PathBuf;

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let project_root = manifest_dir.parent().unwrap();
    let mpv_dir = project_root.join("third_party").join("libmpv");

    println!("cargo:rerun-if-changed=../third_party/libmpv/libmpv.lib");
    if mpv_dir.exists() {
        println!("cargo:rustc-link-search=native={}", mpv_dir.display());
        println!("cargo:rustc-link-lib=dylib=libmpv");
    }
}
