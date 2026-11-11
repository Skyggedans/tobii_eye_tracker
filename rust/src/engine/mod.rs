//! Runtime access to the Tobii Stream Engine shared library.

pub(crate) mod ffi;
pub(crate) mod loader;
pub(crate) mod real;
pub(crate) mod session;

pub(crate) use real::RealFactory;
