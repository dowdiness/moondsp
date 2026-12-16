///|
/// Numeric error codes exported by `get_browser_error_code`.
/// Code `0` represents no error (`browser_error.current is None`); code `3` is
/// reserved/unused for ABI stability.
priv enum BrowserErrorCode {
  NotInitialized
  CompileRejected
  TopologyQueue
  RuntimeControl
  Init
}

///|
fn BrowserErrorCode::to_int32(self : BrowserErrorCode) -> Int32 {
  match self {
    NotInitialized => 1
    CompileRejected => 2
    TopologyQueue => 4
    RuntimeControl => 5
    Init => 6
  }
}

///|
priv struct BrowserError {
  code : BrowserErrorCode
  message : String
}

///|
priv struct BrowserErrorState {
  mut current : BrowserError?
}

///|
let browser_error : BrowserErrorState = { current: None, }

///|
fn clear_browser_error() -> Unit {
  browser_error.current = None
}

///|
fn set_browser_error(code : BrowserErrorCode, message : String) -> Bool {
  browser_error.current = Some({ code, message, })
  false
}

///|
fn set_browser_error_detail(
  code : BrowserErrorCode,
  context : String,
  detail : String,
) -> Bool {
  set_browser_error(code, "\{context}: \{detail}")
}

///|
fn set_browser_not_initialized(context : String) -> Bool {
  set_browser_error(NotInitialized, "\{context}: graph not initialized")
}

///|
fn set_browser_init_error(context : String, failure : String?) -> Bool {
  set_browser_error(
    Init,
    match failure {
      Some(cause) => "\{context}: graph initialization failed: \{cause}"
      None => "\{context}: graph initialization failed"
    },
  )
}

///|
fn set_browser_compile_error(
  context : String,
  error : @moondsp.PatchCompileError,
) -> Bool {
  set_browser_error(
    CompileRejected,
    "\{context}: replacement graph rejected: \{error}",
  )
}

///|
/// Report the rejection a graph owner recorded (its `last_rejection`).
fn[K : @debug.Debug] set_browser_control_error(
  context : String,
  rejection : @moondsp.PatchRejection[K]?,
) -> Bool {
  set_browser_error_detail(
    RuntimeControl,
    context,
    @debug.to_string(rejection.unwrap()),
  )
}

///|
fn set_browser_topology_queue_error(
  context : String,
  error : @moondsp.PatchSwapError,
) -> Bool {
  set_browser_error_detail(TopologyQueue, context, @debug.to_string(error))
}

///|
fn[T] init_graph_slot(
  slot : GraphSlot[T],
  context : String,
  sample_rate : Double,
  block_size : Int32,
) -> Bool {
  if slot.ensure(sample_rate, block_size) is Some(_) {
    clear_browser_error()
    true
  } else {
    set_browser_init_error(context, slot.failure())
  }
}

///|
#export_name("get_browser_last_error")
pub fn get_browser_last_error() -> String {
  match browser_error.current {
    Some(error) => error.message
    None => ""
  }
}

///|
#export_name("get_browser_error_code")
pub fn get_browser_error_code() -> Int32 {
  match browser_error.current {
    Some(error) => error.code.to_int32()
    None => 0
  }
}

///|
#export_name("get_browser_error_length")
pub fn get_browser_error_length() -> Int32 {
  match browser_error.current {
    Some(error) => error.message.length()
    None => 0
  }
}

///|
#export_name("get_browser_error_char")
pub fn get_browser_error_char(i : Int32) -> Int32 {
  match browser_error.current {
    Some(error) => error.message.get(i).map_or(0, UInt16::to_int)
    None => 0
  }
}
