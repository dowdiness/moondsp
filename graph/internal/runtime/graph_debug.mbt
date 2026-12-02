///|
const MAX_DEBUG_ERRORS : Int32 = 32

///|
#derive(Debug, Eq)
pub enum GraphValidationError {
  InvalidInput0(Int32, Int32, Int32)
  InvalidInput1(Int32, Int32, Int32)
}

///|
pub extend GraphValidationError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphValidationError with Eq::{not_equal, equal}

///|
pub impl Show for GraphValidationError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend GraphValidationError with Show::{to_string, output}

///|
pub fn Dsp::enable_debug_validation(self : Dsp) -> Unit {
  self.0.debug_validate = true
}

///|
pub fn Dsp::disable_debug_validation(self : Dsp) -> Unit {
  self.0.debug_validate = false
  self.0.last_validation_errors = []
}

///|
pub fn Dsp::last_validation_errors(self : Dsp) -> Array[GraphValidationError] {
  self.0.last_validation_errors
}

///|
pub fn StereoDsp::enable_debug_validation(self : StereoDsp) -> Unit {
  self.0.debug_validate = true
}

///|
pub fn StereoDsp::disable_debug_validation(self : StereoDsp) -> Unit {
  self.0.debug_validate = false
  self.0.last_validation_errors = []
}

///|
pub fn StereoDsp::last_validation_errors(
  self : StereoDsp,
) -> Array[GraphValidationError] {
  self.0.last_validation_errors
}

///|
/// Check that node's input0 and input1 are within buffer bounds.
/// Called per node in debug mode only. Returns true if valid.
fn validate_node_inputs(
  node : @model.DspNode,
  node_index : Int32,
  buffer_count : Int32,
  errors : Array[GraphValidationError],
) -> Bool {
  let max_valid = buffer_count - 1
  let mut valid = true
  if node.input0() >= 0 && node.input0() >= buffer_count {
    if errors.length() < MAX_DEBUG_ERRORS {
      errors.push(
        GraphValidationError::InvalidInput0(
          node_index,
          node.input0(),
          max_valid,
        ),
      )
    }
    valid = false
  }
  if node.input1() >= 0 && node.input1() >= buffer_count {
    if errors.length() < MAX_DEBUG_ERRORS {
      errors.push(
        GraphValidationError::InvalidInput1(
          node_index,
          node.input1(),
          max_valid,
        ),
      )
    }
    valid = false
  }
  valid
}

///|
/// Shared debug process loop for both mono and stereo graphs.
/// Validates each node's inputs before processing.
/// On violation, fills output with silence and skips to next node.
///
/// Delegates per-node processing to process_node_block (graph_process.mbt),
/// the single source of truth for block-at-a-time node dispatch. Debug mode
/// adds validation before each node; the processing itself is identical.
fn process_debug_loop(
  graph : CompiledGraph,
  context : DspContext,
  sample_count : Int32,
) -> Unit {
  graph.last_validation_errors = []
  let buffer_count = graph.buffers.length()
  let pan = @dsp.Pan::Pan()
  for index = 0; index < graph.nodes.length(); index = index + 1 {
    let node = graph.nodes[index]
    if !validate_node_inputs(
        node,
        index,
        buffer_count,
        graph.last_validation_errors,
      ) {
      // WHY zero all three buffers: stereo nodes (Pan, StereoGain, etc.) write
      // to left_buffers/right_buffers, not the mono buffer. Without zeroing all
      // three, downstream stereo consumers would see stale data from the
      // previous block instead of silence.
      graph.buffers[index].fill(0.0)
      graph.left_buffers[index].fill(0.0)
      graph.right_buffers[index].fill(0.0)
      continue index + 1
    }
    process_node_block(graph, index, context, sample_count, pan)
  }
}

///|
/// Validate all node inputs once before feedback processing.
fn validate_all_nodes(graph : CompiledGraph) -> Bool {
  graph.last_validation_errors = []
  let buffer_count = graph.buffers.length()
  for index = 0; index < graph.nodes.length(); index = index + 1 {
    ignore(
      validate_node_inputs(
        graph.nodes[index],
        index,
        buffer_count,
        graph.last_validation_errors,
      ),
    )
  }
  graph.last_validation_errors.is_empty()
}

///|
/// Debug variant of mono process. Validates each node before processing.
/// For feedback graphs, validates once per block then delegates to the
/// production per-sample feedback path for bit-identical output.
fn Dsp::process_mono_debug(
  self : Dsp,
  context : DspContext,
  output : AudioBuffer,
  sample_count : Int32,
) -> Unit {
  if !self.0.feedback_edges.is_empty() {
    if validate_all_nodes(self.0) {
      self.process_feedback_graph(context, output, sample_count)
    } else {
      output.fill(0.0)
    }
    self.0.last_sanitized_count = @dsp.sanitize_buffer(output, sample_count)
    return
  }
  process_debug_loop(self.0, context, sample_count)
  copy_buffer(self.0.buffers[self.0.buffers.length() - 1], output, sample_count)
  self.0.last_sanitized_count = @dsp.sanitize_buffer(output, sample_count)
}

///|
/// Debug variant of stereo process. Validates each node before processing.
/// For feedback graphs, validates once per block then delegates to the
/// production per-sample feedback path for bit-identical output.
fn StereoDsp::process_stereo_debug(
  self : StereoDsp,
  context : DspContext,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
  sample_count : Int32,
) -> Unit {
  if !self.0.feedback_edges.is_empty() {
    if validate_all_nodes(self.0) {
      self.process_feedback_graph(
        context, left_output, right_output, sample_count,
      )
    } else {
      left_output.fill(0.0)
      right_output.fill(0.0)
    }
    self.0.last_sanitized_count = @dsp.sanitize_buffer(
        left_output, sample_count,
      ) +
      @dsp.sanitize_buffer(right_output, sample_count)
    return
  }
  process_debug_loop(self.0, context, sample_count)
  copy_stereo_buffers(
    self.0.left_buffers[self.0.left_buffers.length() - 1],
    self.0.right_buffers[self.0.right_buffers.length() - 1],
    left_output,
    right_output,
    sample_count,
  )
  self.0.last_sanitized_count = @dsp.sanitize_buffer(left_output, sample_count) +
    @dsp.sanitize_buffer(right_output, sample_count)
}
