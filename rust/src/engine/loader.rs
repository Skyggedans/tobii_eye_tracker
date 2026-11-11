//! Finding, loading and version-gating the Tobii Stream Engine.
//!
//! The library is loaded at run time, never linked: `libtobii.so` on Linux
//! (from an installed `tobii-linux`), `tobii_stream_engine.dll` on Windows
//! (from the user's Tobii software). `TOBII_STREAM_ENGINE_LIB` overrides the
//! search with exactly one path. Whatever is found is asked for its version
//! before anything else is created, and a library that is not 4.x is refused.

// Some search paths and error variants are only reached from tests or from a
// platform this build is not; the module keeps its dead-code allowance.
#![allow(dead_code)]

use std::ffi::{c_char, c_void};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use libloading::Library;

use super::ffi::{
    Api, Device, DeviceUrlFn, GazeFn, HeadFn, PresenceFn, Status, Version, TOBII_ERROR_NO_ERROR,
};

/// The file name a Linux library is opened by, resolved through the loader's
/// search path.
const LINUX_SONAME: &str = "libtobii.so";
/// The file name of the Windows library.
const WINDOWS_DLL: &str = "tobii_stream_engine.dll";

/// Which platform's names and locations apply.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Os {
    Linux,
    Windows,
}

impl Os {
    pub(crate) fn current() -> Os {
        if cfg!(windows) {
            Os::Windows
        } else {
            Os::Linux
        }
    }
}

/// Everything the library search reads from the environment, captured once so
/// the search itself is pure and testable.
#[derive(Debug, Clone)]
pub(crate) struct SearchEnv {
    pub exe_dir: PathBuf,
    pub override_path: Option<PathBuf>,
    pub program_files: Option<PathBuf>,
    pub program_files_x86: Option<PathBuf>,
    pub local_app_data: Option<PathBuf>,
}

impl SearchEnv {
    pub(crate) fn from_process() -> Self {
        let exe_dir = std::env::current_exe()
            .ok()
            .and_then(|exe| exe.parent().map(Path::to_path_buf))
            .unwrap_or_default();
        Self {
            exe_dir,
            override_path: std::env::var_os("TOBII_STREAM_ENGINE_LIB").map(PathBuf::from),
            program_files: std::env::var_os("ProgramFiles").map(PathBuf::from),
            program_files_x86: std::env::var_os("ProgramFiles(x86)").map(PathBuf::from),
            local_app_data: std::env::var_os("LOCALAPPDATA").map(PathBuf::from),
        }
    }
}

/// One place the library may be: a name the loader resolves itself, or a path
/// to open.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Source {
    Soname(&'static str),
    Path(PathBuf),
}

/// The ordered list of places to try, the override alone when it is set.
pub(crate) fn candidates(env: &SearchEnv, os: Os) -> Vec<Source> {
    if let Some(override_path) = &env.override_path {
        return vec![Source::Path(override_path.clone())];
    }
    match os {
        Os::Linux => vec![
            Source::Soname(LINUX_SONAME),
            Source::Path(env.exe_dir.join(LINUX_SONAME)),
            Source::Path(env.exe_dir.join("../lib").join(LINUX_SONAME)),
        ],
        Os::Windows => {
            let mut found = vec![
                Source::Path(env.exe_dir.join(WINDOWS_DLL)),
                Source::Soname(WINDOWS_DLL),
            ];
            for program_files in [&env.program_files, &env.program_files_x86]
                .into_iter()
                .flatten()
            {
                found.push(Source::Path(
                    program_files
                        .join("Tobii")
                        .join("Tobii EyeX")
                        .join(WINDOWS_DLL),
                ));
            }
            if let Some(local_app_data) = &env.local_app_data {
                found.extend(game_hub_dlls(local_app_data));
            }
            found
        }
    }
}

/// The copies Tobii Game Hub keeps under `%LOCALAPPDATA%\TobiiGameHub\app-*`,
/// newest first: an update adds a new `app-*` directory and removes the old.
fn game_hub_dlls(local_app_data: &Path) -> Vec<Source> {
    let Ok(entries) = std::fs::read_dir(local_app_data.join("TobiiGameHub")) else {
        return Vec::new();
    };
    let mut found: Vec<(SystemTime, std::ffi::OsString, PathBuf)> = Vec::new();
    for entry in entries.flatten() {
        let name = entry.file_name();
        if !name.to_string_lossy().starts_with("app-") {
            continue;
        }
        let path = entry.path().join(WINDOWS_DLL);
        let Ok(metadata) = std::fs::metadata(&path) else {
            continue;
        };
        if !metadata.is_file() {
            continue;
        }
        let modified = metadata.modified().unwrap_or(UNIX_EPOCH);
        found.push((modified, name, path));
    }
    found.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
    found
        .into_iter()
        .map(|(_, _, path)| Source::Path(path))
        .collect()
}

/// A loaded library together with every function tobii-hub calls.
#[derive(Debug)]
pub(crate) struct Engine {
    // Keeps the library mapped for as long as the symbols are callable.
    #[allow(dead_code)]
    library: Library,
    symbols: Symbols,
    version: Version,
}

impl Engine {
    pub(crate) fn version(&self) -> Version {
        self.version
    }

    pub(crate) fn symbols(&self) -> &Symbols {
        &self.symbols
    }

    fn from_library(library: Library) -> Result<Engine, LoadError> {
        // SAFETY: the library stays mapped inside `Engine` for as long as the
        // pointers below are callable, and each name and type is the Stream
        // Engine 4.x declaration.
        let symbols = unsafe { Symbols::resolve(&library)? };
        let mut version = Version::default();
        // SAFETY: `tobii_get_api_version` writes one `Version` through a valid
        // pointer; it is called before anything else is created.
        let status = unsafe { (symbols.get_api_version)(&mut version) };
        if status != TOBII_ERROR_NO_ERROR {
            return Err(LoadError::VersionCall { status });
        }
        check_version(&version)?;
        Ok(Engine {
            library,
            symbols,
            version,
        })
    }
}

/// The function table of a loaded Stream Engine.
#[derive(Debug)]
pub(crate) struct Symbols {
    pub get_api_version: unsafe extern "C" fn(*mut Version) -> Status,
    pub api_create: unsafe extern "C" fn(*mut *mut Api, *const c_void, *const c_void) -> Status,
    pub api_destroy: unsafe extern "C" fn(*mut Api) -> Status,
    pub enumerate: unsafe extern "C" fn(*mut Api, Option<DeviceUrlFn>, *mut c_void) -> Status,
    pub device_create:
        unsafe extern "C" fn(*mut Api, *const c_char, i32, *mut *mut Device) -> Status,
    pub device_destroy: unsafe extern "C" fn(*mut Device) -> Status,
    pub device_process_callbacks: unsafe extern "C" fn(*mut Device) -> Status,
    pub gaze_subscribe: unsafe extern "C" fn(*mut Device, Option<GazeFn>, *mut c_void) -> Status,
    pub gaze_unsubscribe: unsafe extern "C" fn(*mut Device) -> Status,
    pub head_subscribe: unsafe extern "C" fn(*mut Device, Option<HeadFn>, *mut c_void) -> Status,
    pub head_unsubscribe: unsafe extern "C" fn(*mut Device) -> Status,
    pub presence_subscribe:
        unsafe extern "C" fn(*mut Device, Option<PresenceFn>, *mut c_void) -> Status,
    pub presence_unsubscribe: unsafe extern "C" fn(*mut Device) -> Status,
    pub error_message: Option<unsafe extern "C" fn(Status) -> *const c_char>,
}

impl Symbols {
    /// # Safety
    ///
    /// The library must stay loaded for as long as any resolved pointer is
    /// called; `Engine` holds it.
    unsafe fn resolve(library: &Library) -> Result<Symbols, LoadError> {
        // SAFETY: each name is a Stream Engine 4.x export and each `T` is that
        // export's C signature.
        unsafe {
            Ok(Symbols {
                get_api_version: required(library, "tobii_get_api_version")?,
                api_create: required(library, "tobii_api_create")?,
                api_destroy: required(library, "tobii_api_destroy")?,
                enumerate: required(library, "tobii_enumerate_local_device_urls")?,
                device_create: required(library, "tobii_device_create")?,
                device_destroy: required(library, "tobii_device_destroy")?,
                device_process_callbacks: required(library, "tobii_device_process_callbacks")?,
                gaze_subscribe: required(library, "tobii_gaze_point_subscribe")?,
                gaze_unsubscribe: required(library, "tobii_gaze_point_unsubscribe")?,
                head_subscribe: required(library, "tobii_head_pose_subscribe")?,
                head_unsubscribe: required(library, "tobii_head_pose_unsubscribe")?,
                presence_subscribe: required(library, "tobii_user_presence_subscribe")?,
                presence_unsubscribe: required(library, "tobii_user_presence_unsubscribe")?,
                error_message: library
                    .get(b"tobii_error_message")
                    .ok()
                    .map(|symbol| *symbol),
            })
        }
    }
}

/// # Safety
///
/// `T` must be the C signature of the named export.
unsafe fn required<T: Copy>(library: &Library, name: &'static str) -> Result<T, LoadError> {
    // SAFETY: the caller guarantees `T` matches the symbol's signature, and the
    // library outlives the copy of the pointer made here.
    let symbol = unsafe { library.get::<T>(name.as_bytes()) }
        .map_err(|_| LoadError::MissingSymbol { name })?;
    Ok(*symbol)
}

/// Everything that can go wrong between "there should be a tracker" and a
/// usable function table.
#[derive(Debug, thiserror::Error)]
pub(crate) enum LoadError {
    #[error("no Stream Engine library found; tried: {tried:?}")]
    NotFound { tried: Vec<String> },
    #[error("could not load {path}: {error}")]
    Open {
        path: String,
        error: libloading::Error,
    },
    #[error("the Stream Engine library is missing the symbol {name}")]
    MissingSymbol { name: &'static str },
    #[error("tobii_get_api_version failed with status {status}")]
    VersionCall { status: Status },
    #[error("the Stream Engine is version {version}; tobii-hub needs 4.x")]
    UnsupportedVersion { version: Version },
}

/// The version gate: every 4.x is accepted, anything else refused by number.
pub(crate) fn check_version(version: &Version) -> Result<(), LoadError> {
    if version.major == 4 {
        Ok(())
    } else {
        Err(LoadError::UnsupportedVersion { version: *version })
    }
}

pub(crate) fn load(env: &SearchEnv, os: Os) -> Result<Engine, LoadError> {
    let mut tried = Vec::new();
    for source in candidates(env, os) {
        let (label, attempt) = match &source {
            Source::Soname(name) => ((*name).to_string(), {
                // SAFETY: opening a shared library; it is owned by `Engine`
                // once the symbols resolve.
                unsafe { Library::new(name) }
            }),
            Source::Path(path) => (path.display().to_string(), {
                // SAFETY: opening a shared library; it is owned by `Engine`
                // once the symbols resolve.
                unsafe { Library::new(path) }
            }),
        };
        match attempt {
            Ok(library) => return Engine::from_library(library),
            Err(error) => {
                if let Source::Path(path) = &source {
                    if path.is_file() {
                        return Err(LoadError::Open { path: label, error });
                    }
                }
                tried.push(label);
            }
        }
    }
    Err(LoadError::NotFound { tried })
}

#[cfg(test)]
mod fake_engine {
    use std::path::PathBuf;

    fn path(name: &str) -> PathBuf {
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("tests/fake-engine")
            .join(name);
        assert!(
            path.exists(),
            "run rust/tests/fake-engine/build.sh first ({})",
            path.display()
        );
        path
    }

    pub(super) fn old_version_path() -> PathBuf {
        path("libfake_stream_engine_old.so")
    }

    pub(super) fn incomplete_path() -> PathBuf {
        path("libfake_incomplete.so")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[cfg(test)]
    impl SearchEnv {
        fn for_test(override_path: Option<PathBuf>) -> Self {
            Self {
                exe_dir: PathBuf::from("/app"),
                override_path,
                program_files: None,
                program_files_x86: None,
                local_app_data: None,
            }
        }
    }

    #[test]
    fn the_override_is_the_only_candidate_when_set() {
        let env = SearchEnv::for_test(Some(PathBuf::from("/opt/tobii/libtobii.so")));
        assert_eq!(
            candidates(&env, Os::Linux),
            vec![Source::Path(PathBuf::from("/opt/tobii/libtobii.so"))]
        );
    }

    #[test]
    fn linux_tries_the_soname_first_then_beside_the_executable() {
        let env = SearchEnv::for_test(None);
        assert_eq!(
            candidates(&env, Os::Linux),
            vec![
                Source::Soname("libtobii.so"),
                Source::Path(env.exe_dir.join("libtobii.so")),
                Source::Path(env.exe_dir.join("../lib/libtobii.so")),
            ]
        );
    }

    #[test]
    fn a_version_4_is_accepted_and_2_2_2_is_refused() {
        assert!(check_version(&Version {
            major: 4,
            minor: 25,
            revision: 0,
            build: 3
        })
        .is_ok());
        let err = check_version(&Version {
            major: 2,
            minor: 2,
            revision: 2,
            build: 363,
        })
        .unwrap_err();
        let text = err.to_string();
        assert!(text.contains("2.2.2"), "{text}");
        assert!(text.contains("4.x"), "{text}");
    }

    #[test]
    fn a_set_but_missing_override_is_the_only_path_tried() {
        let env = SearchEnv::for_test(Some(PathBuf::from("/nonexistent/libtobii.so")));
        let err = load(&env, Os::Linux).unwrap_err();
        let LoadError::NotFound { tried } = err else {
            panic!("{err:?}")
        };
        assert_eq!(tried.len(), 1);
        assert!(tried[0].contains("/nonexistent/libtobii.so"));
    }

    #[test]
    fn tobii_game_hub_apps_are_newest_first() {
        use std::time::{Duration, SystemTime};
        let dir = tempfile::tempdir().unwrap();
        // The newer file lives in the alphabetically smaller directory, so only the
        // modification time can put it first; the name tie-break would do the opposite.
        let new = dir
            .path()
            .join("TobiiGameHub/app-a/tobii_stream_engine.dll");
        let old = dir
            .path()
            .join("TobiiGameHub/app-b/tobii_stream_engine.dll");
        for path in [&old, &new] {
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        }
        std::fs::File::create(&old)
            .unwrap()
            .set_modified(SystemTime::UNIX_EPOCH + Duration::from_secs(1))
            .unwrap();
        std::fs::File::create(&new)
            .unwrap()
            .set_modified(SystemTime::UNIX_EPOCH + Duration::from_secs(2))
            .unwrap();
        let env = SearchEnv {
            exe_dir: PathBuf::new(),
            override_path: None,
            program_files: None,
            program_files_x86: None,
            local_app_data: Some(dir.path().to_path_buf()),
        };
        let found = candidates(&env, Os::Windows);
        let old_at = found
            .iter()
            .position(|s| s == &Source::Path(old.clone()))
            .unwrap();
        let new_at = found
            .iter()
            .position(|s| s == &Source::Path(new.clone()))
            .unwrap();
        assert!(new_at < old_at, "{found:?}");
    }

    #[test]
    #[ignore = "needs rust/tests/fake-engine/build.sh"]
    fn an_old_fake_library_is_refused_before_api_create() {
        let env = SearchEnv::for_test(Some(fake_engine::old_version_path()));
        let err = load(&env, Os::Linux).unwrap_err();
        assert!(
            matches!(err, LoadError::UnsupportedVersion { .. }),
            "{err:?}"
        );
        assert!(err.to_string().contains("2.2.2"));
    }

    #[test]
    #[ignore = "needs rust/tests/fake-engine/build.sh"]
    fn a_missing_symbol_names_the_symbol() {
        let env = SearchEnv::for_test(Some(fake_engine::incomplete_path()));
        let err = load(&env, Os::Linux).unwrap_err();
        match err {
            LoadError::MissingSymbol { name } => assert_eq!(name, "tobii_api_create"),
            other => panic!("{other:?}"),
        }
    }
}
