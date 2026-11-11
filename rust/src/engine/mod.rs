//! Runtime access to the Tobii Stream Engine shared library.

pub(crate) mod ffi;
pub(crate) mod loader;
pub(crate) mod real;
pub(crate) mod session;

// The plugin entry point (Task 6) imports it from here; until it lands the
// compiler cannot see the use.
#[allow(unused_imports)]
pub(crate) use real::RealFactory;
