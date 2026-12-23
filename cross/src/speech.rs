use std::{ffi::{CStr, CString, c_char, c_int, c_void}, path::Path, ptr};

// The parts of include/transcribe.h that Talky uses. `sizes()` checks the layouts against the runtime.
#[repr(C)]
struct LoadParams {
    struct_size: u64,
    backend: c_int,
    device: *mut c_void,
    no_mmap: bool,
    metadata_only: bool,
}

#[repr(C)]
struct SessionParams {
    struct_size: u64,
    n_threads: c_int,
    kv_type: c_int,
    n_ctx: i32,
}

#[repr(C)]
struct RunParams {
    struct_size: u64,
    task: c_int,
    timestamps: c_int,
    pnc: c_int,
    itn: c_int,
    diarize: c_int,
    language: *const c_char,
    target_language: *const c_char,
    keep_special_tags: bool,
    family: *const c_void,
    spec_k_drafts: i32,
    vocabulary: *const *const c_char,
    n_vocabulary: i32,
    prompt: *const c_char,
    prefix: *const c_char,
    transcript_style: c_int,
}

const ABI_MODEL_LOAD_PARAMS: c_int = 0;
const ABI_SESSION_PARAMS: c_int = 1;
const ABI_RUN_PARAMS: c_int = 2;
const BACKEND_VULKAN: c_int = 3;
const TRANSCRIPT_STYLE_CLEAN: c_int = 2;

// The Windows package has no import library, so the linker builds one from these names.
#[cfg_attr(windows, link(name = "transcribe", kind = "raw-dylib"))]
#[cfg_attr(not(windows), link(name = "transcribe"))]
unsafe extern "C" {
    fn transcribe_status_string(status: c_int) -> *const c_char;
    fn transcribe_version() -> *const c_char;
    fn transcribe_abi_struct_size(which: c_int) -> usize;
    fn transcribe_init_backends_default() -> c_int;
    fn transcribe_device_count() -> c_int;
    fn transcribe_backend_available(kind: c_int) -> bool;
    fn transcribe_model_load_params_init(params: *mut LoadParams);
    fn transcribe_session_params_init(params: *mut SessionParams);
    fn transcribe_run_params_init(params: *mut RunParams);
    fn transcribe_open(path: *const c_char, load: *const LoadParams, session: *const SessionParams, out: *mut *mut c_void) -> c_int;
    fn transcribe_session_free(session: *mut c_void);
    fn transcribe_get_model(session: *const c_void) -> *const c_void;
    fn transcribe_model_backend(model: *const c_void) -> *const c_char;
    fn transcribe_run(session: *mut c_void, pcm: *const f32, n_samples: c_int, params: *const RunParams) -> c_int;
    fn transcribe_full_text(session: *const c_void) -> *const c_char;
}

fn text(pointer: *const c_char) -> String {
    if pointer.is_null() { String::new() } else { unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned() }
}

fn check(status: c_int) -> Result<(), String> {
    if status == 0 { Ok(()) } else { Err(text(unsafe { transcribe_status_string(status) })) }
}

fn c(text: &str) -> Result<CString, String> {
    CString::new(text).map_err(|error| error.to_string())
}

/// The version of the loaded runtime.
pub fn version() -> String {
    text(unsafe { transcribe_version() })
}

/// True when the structs above have the size the runtime expects.
pub fn sizes() -> bool {
    let size = |which| unsafe { transcribe_abi_struct_size(which) };
    size(ABI_MODEL_LOAD_PARAMS) == size_of::<LoadParams>() && size(ABI_SESSION_PARAMS) == size_of::<SessionParams>() && size(ABI_RUN_PARAMS) == size_of::<RunParams>()
}

/// Loads the compute backends next to the runtime. Returns how many devices can run a model, and whether Vulkan is one.
pub fn backends() -> Result<(i32, bool), String> {
    check(unsafe { transcribe_init_backends_default() })?;
    Ok(unsafe { (transcribe_device_count(), transcribe_backend_available(BACKEND_VULKAN)) })
}

/// Wraps one native session. All calls come from the same thread,
/// and the session stays warm between utterances.
pub struct Speech {
    session: *mut c_void,
    model: String,
}

impl Drop for Speech {
    fn drop(&mut self) {
        self.unload();
    }
}

impl Speech {
    pub fn new() -> Speech {
        Speech { session: ptr::null_mut(), model: String::new() }
    }

    pub fn loaded(&self) -> bool {
        !self.session.is_null()
    }

    pub fn unload(&mut self) {
        if self.loaded() {
            unsafe { transcribe_session_free(self.session) };
        }
        (self.session, self.model) = (ptr::null_mut(), String::new());
    }

    /// The backend the loaded model runs on, such as "Vulkan0" or "CPU".
    pub fn backend(&self) -> String {
        if self.loaded() { text(unsafe { transcribe_model_backend(transcribe_get_model(self.session)) }) } else { String::new() }
    }

    pub fn load(&mut self, model: &Path) -> Result<(), String> {
        let name = model.to_string_lossy().into_owned();
        if self.loaded() && self.model == name {
            return Ok(());
        }
        self.unload();
        backends()?;
        let path = c(&name)?;
        unsafe {
            let (mut loading, mut params): (LoadParams, SessionParams) = (std::mem::zeroed(), std::mem::zeroed());
            transcribe_model_load_params_init(&mut loading);
            transcribe_session_params_init(&mut params);
            check(transcribe_open(path.as_ptr(), &loading, &params, &mut self.session))?;
        }
        self.model = name;
        Ok(())
    }

    /// Transcribes 16 kHz mono speech. `vocabulary` biases models that support custom terms. Others ignore it.
    pub fn decode(&mut self, samples: &[f32], model: &Path, language: &str, clean: bool, vocabulary: &[String]) -> Result<String, String> {
        if samples.len() <= 4000 {
            return Err("Zu kurz aufgenommen".into());
        }
        if !samples.iter().any(|sample| sample.abs() > 0.003) {
            return Err("Kein Mikrofonsignal".into());
        }
        self.load(model)?;
        let language = c(language)?;
        let terms: Vec<CString> = vocabulary.iter().take(40).filter_map(|term| CString::new(term.as_str()).ok()).collect();
        let list: Vec<*const c_char> = terms.iter().map(|term| term.as_ptr()).collect();
        let heard = unsafe {
            let mut params: RunParams = std::mem::zeroed();
            transcribe_run_params_init(&mut params);
            if clean {
                params.transcript_style = TRANSCRIPT_STYLE_CLEAN;
            }
            if !list.is_empty() {
                (params.vocabulary, params.n_vocabulary) = (list.as_ptr(), list.len() as i32);
            }
            if !language.is_empty() {
                params.language = language.as_ptr();
            }
            check(transcribe_run(self.session, samples.as_ptr(), samples.len() as c_int, &params))?;
            text(transcribe_full_text(self.session))
        };
        let heard = heard.trim();
        if heard.is_empty() { Err("Keine Sprache erkannt".into()) } else { Ok(heard.into()) }
    }
}
