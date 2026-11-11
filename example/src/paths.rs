//! Where the host finds the Flutter asset bundle and ICU data.
//!
//! Packaged builds put both beside the binary on Windows and under
//! `share/tobii-hub` on Linux; `FLUTTER_ASSET_DIR` and `FLUTTER_ICU_DATA`
//! override either lookup with exactly one path.

use std::fmt;
use std::path::{Path, PathBuf};

/// Which packaging layout applies.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Platform {
    Linux,
    Windows,
}

impl Platform {
    pub fn current() -> Platform {
        if cfg!(windows) {
            Platform::Windows
        } else {
            Platform::Linux
        }
    }
}

/// Nothing usable was found; the caller prints this and exits.
#[derive(Debug)]
pub struct PathError {
    pub what: &'static str,
    pub tried: Vec<PathBuf>,
}

impl fmt::Display for PathError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let tried: Vec<String> = self
            .tried
            .iter()
            .map(|path| path.display().to_string())
            .collect();
        write!(
            f,
            "could not find {}; tried: {}",
            self.what,
            tried.join(", ")
        )
    }
}

impl std::error::Error for PathError {}

/// The `flutter build bundle` directory: `flutter_assets` beside the binary,
/// or the Linux install's `share/tobii-hub` as the last fallback.
pub fn resolve_assets(
    exe_dir: &Path,
    env: Option<PathBuf>,
    platform: Platform,
) -> Result<PathBuf, PathError> {
    resolve(
        "the Flutter asset bundle",
        "flutter_assets",
        exe_dir,
        env,
        platform,
        Path::is_dir,
    )
}

/// `icudtl.dat`: shipped separately by official engine builds, so the
/// embedder has to be told where it lives.
pub fn resolve_icu(
    exe_dir: &Path,
    env: Option<PathBuf>,
    platform: Platform,
) -> Result<PathBuf, PathError> {
    resolve(
        "icudtl.dat",
        "icudtl.dat",
        exe_dir,
        env,
        platform,
        Path::is_file,
    )
}

fn resolve(
    what: &'static str,
    name: &str,
    exe_dir: &Path,
    env: Option<PathBuf>,
    platform: Platform,
    exists: fn(&Path) -> bool,
) -> Result<PathBuf, PathError> {
    if let Some(path) = env {
        if exists(&path) {
            return Ok(path);
        }
        return Err(PathError {
            what,
            tried: vec![path],
        });
    }
    let mut tried = vec![exe_dir.join(name)];
    if platform == Platform::Linux {
        tried.push(exe_dir.join("../share/tobii-hub").join(name));
    }
    for candidate in &tried {
        if exists(candidate) {
            return Ok(candidate.clone());
        }
    }
    Err(PathError { what, tried })
}

#[cfg(test)]
mod tests {
    use super::{resolve_assets, resolve_icu, Platform};
    use std::path::{Path, PathBuf};

    #[test]
    fn the_environment_value_wins_when_it_exists() {
        let dir = tempfile::tempdir().unwrap();
        let assets = dir.path().join("assets");
        std::fs::create_dir_all(&assets).unwrap();
        assert_eq!(
            resolve_assets(Path::new("/app"), Some(assets.clone()), Platform::Linux).unwrap(),
            assets
        );
    }

    #[test]
    fn a_set_but_missing_environment_value_is_an_error_naming_only_it() {
        let missing = PathBuf::from("/nonexistent/flutter_assets");
        let err =
            resolve_assets(Path::new("/app"), Some(missing.clone()), Platform::Linux).unwrap_err();
        assert_eq!(err.tried, vec![missing]);
    }

    #[test]
    fn without_an_environment_value_the_executable_directory_is_used() {
        let dir = tempfile::tempdir().unwrap();
        let assets = dir.path().join("flutter_assets");
        std::fs::create_dir_all(&assets).unwrap();
        assert_eq!(
            resolve_assets(dir.path(), None, Platform::Linux).unwrap(),
            assets
        );
    }

    #[test]
    fn the_linux_share_directory_is_the_last_fallback() {
        let dir = tempfile::tempdir().unwrap();
        let bin = dir.path().join("bin");
        let share = bin.join("../share/tobii-hub/flutter_assets");
        std::fs::create_dir_all(&share).unwrap();
        assert_eq!(resolve_assets(&bin, None, Platform::Linux).unwrap(), share);
    }

    #[test]
    fn a_missing_asset_directory_lists_every_candidate() {
        let dir = tempfile::tempdir().unwrap();
        let err = resolve_assets(dir.path(), None, Platform::Linux).unwrap_err();
        assert_eq!(
            err.tried,
            vec![
                dir.path().join("flutter_assets"),
                dir.path().join("../share/tobii-hub/flutter_assets")
            ]
        );
    }

    #[test]
    fn the_icu_environment_value_wins_when_it_exists() {
        let dir = tempfile::tempdir().unwrap();
        let icu = dir.path().join("icudtl.dat");
        std::fs::write(&icu, b"icu").unwrap();
        assert_eq!(
            resolve_icu(Path::new("/app"), Some(icu.clone()), Platform::Linux).unwrap(),
            icu
        );
    }

    #[test]
    fn a_set_but_missing_icu_value_is_an_error_naming_only_it() {
        let missing = PathBuf::from("/nonexistent/icudtl.dat");
        let err =
            resolve_icu(Path::new("/app"), Some(missing.clone()), Platform::Linux).unwrap_err();
        assert_eq!(err.tried, vec![missing]);
    }

    #[test]
    fn without_an_environment_value_the_icu_beside_the_executable_is_used() {
        let dir = tempfile::tempdir().unwrap();
        let icu = dir.path().join("icudtl.dat");
        std::fs::write(&icu, b"icu").unwrap();
        assert_eq!(resolve_icu(dir.path(), None, Platform::Linux).unwrap(), icu);
    }

    #[test]
    fn the_linux_share_directory_is_the_icu_fallback() {
        let dir = tempfile::tempdir().unwrap();
        let bin = dir.path().join("bin");
        let share = bin.join("../share/tobii-hub/icudtl.dat");
        std::fs::create_dir_all(share.parent().unwrap()).unwrap();
        std::fs::write(&share, b"icu").unwrap();
        assert_eq!(resolve_icu(&bin, None, Platform::Linux).unwrap(), share);
    }

    #[test]
    fn a_missing_icu_file_lists_every_candidate() {
        let dir = tempfile::tempdir().unwrap();
        let err = resolve_icu(dir.path(), None, Platform::Linux).unwrap_err();
        assert_eq!(
            err.tried,
            vec![
                dir.path().join("icudtl.dat"),
                dir.path().join("../share/tobii-hub/icudtl.dat")
            ]
        );
    }
}
