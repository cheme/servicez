//! Output format selector used by the jam-render example services.

pub const OutputFormat = enum(u32) {
    toml = 0,
    json = 1,
    _,
    // TODO @cheme add functions where it is used, a proper api
};
