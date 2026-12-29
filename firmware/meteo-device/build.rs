use std::{env, fs, path::Path};

fn main() {
    embuild::espidf::sysenv::output();
    let config = Path::new("../../local/cloud.json");
    println!("cargo:rerun-if-changed={}", config.display());
    let json: serde_json::Value = match fs::read(config) {
        Ok(bytes) => serde_json::from_slice(&bytes)
            .unwrap_or_else(|_| panic!("Invalid local cloud configuration")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => serde_json::Value::Null,
        Err(_) => panic!("Cannot read local cloud configuration"),
    };
    let url = json
        .get("SUPABASE_URL")
        .and_then(|v| v.as_str())
        .unwrap_or_default();
    if !url.is_empty() {
        let project = url
            .strip_prefix("https://")
            .and_then(|s| s.strip_suffix(".supabase.co"));
        assert!(
            project.is_some_and(|s| !s.is_empty()
                && s.len() <= 63
                && s.bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())),
            "Invalid Supabase project URL"
        );
    }
    // Never pass project details on the command line or include the app key.
    let out = env::var_os("OUT_DIR").expect("Cargo provides OUT_DIR");
    fs::write(Path::new(&out).join("project.txt"), url)
        .expect("Cannot write generated project file");
}
