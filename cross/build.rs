use sha2::{Digest, Sha256};
use std::{env, fs, path::{Path, PathBuf}, process::Command};

// Update the version, the digests and the contract hash together with include/transcribe.h.
const RUNTIME: &str = "0.6.0";
const CONTRACT: &str = "bbf5386cbd965136";

fn run(command: &mut Command) {
    assert!(command.status().expect("curl and tar are required").success(), "{command:?} failed");
}

fn main() {
    let root = env::var("CARGO_MANIFEST_DIR").unwrap();
    let plist = fs::read_to_string(Path::new(&root).join("../Resources/Info.plist")).unwrap();
    let version = plist.split("<key>CFBundleShortVersionString</key><string>").nth(1).and_then(|rest| rest.split('<').next());
    println!("cargo:rustc-env=TALKY_VERSION={}", version.expect("version in Info.plist"));
    println!("cargo:rerun-if-changed=../Resources/Info.plist");
    println!("cargo:rerun-if-changed=build.rs");

    let os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    let (package, digest) = match (os.as_str(), env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str()) {
        ("linux", "x86_64") => ("linux-x64-cpu-vulkan", "2dccc0b66ebd438f0972bdd3f1af0208b51261cb2cda96fa268a8334e0d42da2"),
        ("windows", "x86_64") => ("win32-x64-cpu-vulkan", "bcd2bbfd93ea881e388c49965fc43f89d003d25d03bb1de6c1965e9d8119502c"),
        // Only for running the tests on the Mac the main app is developed on.
        ("macos", "aarch64") => ("darwin-arm64-metal", "d55dee6c7b9fcf7e3389476c85e3d3bc127b3dcdbae6ea8fef2a2b5415060052"),
        target => panic!("no pinned transcribe.cpp runtime for {target:?}"),
    };
    let vendor = Path::new(&root).join("target/vendor");
    let archive = format!("{package}-{RUNTIME}.tgz");
    fs::create_dir_all(&vendor).unwrap();
    if !vendor.join(&archive).exists() {
        let url = format!("https://registry.npmjs.org/@transcribe-cpp/{package}/-/{archive}");
        run(Command::new("curl").current_dir(&vendor).args(["-fsSL", "--retry", "3", &url, "-o", "download.tmp"]));
        fs::rename(vendor.join("download.tmp"), vendor.join(&archive)).unwrap();
    }
    let hash: String = Sha256::digest(fs::read(vendor.join(&archive)).unwrap()).iter().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(hash, digest, "{archive} does not match its pinned digest");
    // The archive unpacks into `package`. Relative paths keep every tar happy on Windows.
    let lib = vendor.join(package).join("package");
    if !lib.join("contract.json").exists() {
        fs::create_dir_all(vendor.join(package)).unwrap();
        run(Command::new("tar").current_dir(&vendor).args(["-xzf", &archive, "-C", package]));
    }
    assert!(fs::read_to_string(lib.join("contract.json")).unwrap().contains(CONTRACT), "runtime does not match include/transcribe.h");

    // The libraries go next to the executable, where it looks for them once packaged.
    // Cargo also puts that folder on the library path of `cargo run` and `cargo test`.
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let bin = out.ancestors().find(|path| path.ends_with("build")).and_then(Path::parent).expect("target folder").to_path_buf();
    for entry in fs::read_dir(&lib).unwrap().flatten() {
        let (from, to) = (entry.path(), bin.join(entry.file_name()));
        let library = from.extension().is_some_and(|kind| kind == "so" || kind == "dll" || kind == "dylib");
        if library && fs::metadata(&to).map(|file| file.len()).ok() != entry.metadata().map(|file| file.len()).ok() {
            fs::copy(&from, &to).unwrap();
        }
    }
    fs::create_dir_all(bin.join("licenses")).unwrap();
    for entry in fs::read_dir(lib.join("licenses")).unwrap().flatten() {
        fs::copy(entry.path(), bin.join("licenses").join(entry.file_name())).unwrap();
    }
    crates(&root, &bin.join("licenses/crates"));
    println!("cargo:rerun-if-changed=Cargo.lock");
    println!("cargo:rustc-link-search=native={}", bin.display());
    println!("cargo:rustc-env=TALKY_RUNTIME={package}");
    if os == "linux" {
        println!("cargo:rustc-link-arg=-Wl,-rpath,$ORIGIN");
        println!("cargo:rustc-link-arg=-Wl,-rpath-link,{}", bin.display());
    }
}

// Every crate built into the app for this target: one line each in crates.txt, with its license files beside it.
fn crates(root: &str, folder: &Path) {
    let target = env::var("TARGET").unwrap();
    let output = Command::new(env::var("CARGO").unwrap()).current_dir(root)
        .args(["metadata", "--format-version", "1", "--locked", "--offline", "--filter-platform", &target])
        .output().expect("cargo metadata");
    assert!(output.status.success(), "cargo metadata failed: {}", String::from_utf8_lossy(&output.stderr));
    let metadata: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
    let used: Vec<&str> = metadata["resolve"]["nodes"].as_array().unwrap().iter().filter_map(|node| node["id"].as_str()).collect();
    let _ = fs::remove_dir_all(folder);
    fs::create_dir_all(folder).unwrap();
    let mut list = String::new();
    for package in metadata["packages"].as_array().unwrap() {
        let name = package["name"].as_str().unwrap();
        if name == "talky" || !used.contains(&package["id"].as_str().unwrap()) {
            continue;
        }
        let label = format!("{name}-{}", package["version"].as_str().unwrap());
        list += &format!("{label}: {}\n", package["license"].as_str().unwrap_or("see its files"));
        let source = Path::new(package["manifest_path"].as_str().unwrap()).parent().unwrap();
        for entry in fs::read_dir(source).unwrap().flatten() {
            let file = entry.file_name().to_string_lossy().to_uppercase();
            if entry.path().is_file() && ["LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE"].iter().any(|start| file.starts_with(start)) {
                fs::create_dir_all(folder.join(&label)).unwrap();
                fs::copy(entry.path(), folder.join(&label).join(entry.file_name())).unwrap();
            }
        }
    }
    fs::write(folder.join("crates.txt"), list).unwrap();
}
