///|
const BROWSER_ERROR_NONE : Int32 = 0

///|
const BROWSER_ERROR_NOT_INITIALIZED : Int32 = 1

///|
const BROWSER_ERROR_COMPILE_REJECTED : Int32 = 2

///|
const BROWSER_ERROR_HOT_SWAP_QUEUE : Int32 = 3

///|
const BROWSER_ERROR_TOPOLOGY_QUEUE : Int32 = 4

///|
const BROWSER_ERROR_RUNTIME_CONTROL : Int32 = 5

///|
const BROWSER_ERROR_INIT : Int32 = 6

///|
let browser_last_error : @ref.Ref[String] = Ref("")

///|
let browser_last_error_code : @ref.Ref[Int32] = Ref(BROWSER_ERROR_NONE)

///|
fn clear_browser_error() -> Unit {
  browser_last_error.val = ""
  browser_last_error_code.val = BROWSER_ERROR_NONE
}

///|
fn set_browser_error(code : Int32, message : String) -> Bool {
  browser_last_error.val = message
  browser_last_error_code.val = code
  false
}

///|
fn set_browser_error_detail(
  code : Int32,
  context : String,
  detail : String,
) -> Bool {
  set_browser_error(code, "\{context}: \{detail}")
}

///|
fn set_browser_not_initialized(context : String) -> Bool {
  set_browser_error(
    BROWSER_ERROR_NOT_INITIALIZED,
    "\{context}: graph not initialized",
  )
}

///|
fn set_browser_init_error(context : String, failure : String?) -> Bool {
  set_browser_error(
    BROWSER_ERROR_INIT,
    match failure {
      Some(cause) => "\{context}: graph initialization failed: \{cause}"
      None => "\{context}: graph initialization failed"
    },
  )
}

///|
fn set_browser_compile_error(
  context : String,
  error : @moondsp.GraphCompileError,
) -> Bool {
  set_browser_error(
    BROWSER_ERROR_COMPILE_REJECTED,
    "\{context}: replacement graph rejected: \{error}",
  )
}

///|
/// Report the rejection a graph owner recorded (its `last_rejection`).
fn[K : @debug.Debug] set_browser_control_error(
  context : String,
  rejection : @moondsp.GraphRejection[K]?,
) -> Bool {
  set_browser_error_detail(
    BROWSER_ERROR_RUNTIME_CONTROL,
    context,
    @debug.to_string(rejection.unwrap()),
  )
}

///|
fn set_browser_hot_swap_queue_error(
  context : String,
  error : @moondsp.HotSwapQueueError,
) -> Bool {
  set_browser_error_detail(
    BROWSER_ERROR_HOT_SWAP_QUEUE,
    context,
    @debug.to_string(error),
  )
}

///|
fn set_browser_topology_queue_error(
  context : String,
  error : @moondsp.GraphTopologyQueueError,
) -> Bool {
  set_browser_error_detail(
    BROWSER_ERROR_TOPOLOGY_QUEUE,
    context,
    @debug.to_string(error),
  )
}

///|
#export_name("get_browser_last_error")
pub fn get_browser_last_error() -> String {
  browser_last_error.val
}

///|
#export_name("get_browser_error_code")
pub fn get_browser_error_code() -> Int32 {
  browser_last_error_code.val
}

///|
#export_name("get_browser_error_length")
pub fn get_browser_error_length() -> Int32 {
  browser_last_error.val.length()
}

///|
#export_name("get_browser_error_char")
pub fn get_browser_error_char(i : Int32) -> Int32 {
  let s = browser_last_error.val
  if i < 0 || i >= s.length() {
    0
  } else {
    s[i].to_int()
  }
}
