//! The library behind the website's figures. Requests and replies are text.
//!
//! A request is one line per target, `bytes 2c0a` or `char 233`, then
//! optionally saved tables. A reply starts with `ok` or `error`, then a newline.

use findchars::{BuildError, Engine, EngineBuilder, Matches, Tables};

fn builder(request: &str) -> Result<EngineBuilder, BuildError> {
    let split = request.find("findchars-tables").unwrap_or(request.len());
    let (targets, tables) = request.split_at(split);
    let mut builder = Engine::builder();
    for (i, line) in targets.lines().enumerate() {
        let (kind, value) = line.split_once(' ').unwrap_or((line, ""));
        let name = format!("t{i}");
        builder = match kind {
            "char" => {
                let c = value.parse().ok().and_then(char::from_u32);
                builder.char(&name, c.unwrap_or('\u{FFFD}'))
            }
            _ => builder.bytes(&name, unhex(value)),
        };
    }
    if !tables.is_empty() {
        builder = builder.tables(tables.parse::<Tables>()?);
    }
    Ok(builder)
}

fn unhex(text: &str) -> Vec<u8> {
    let digits = text.as_bytes().chunks(2);
    digits
        .filter_map(|d| u8::from_str_radix(std::str::from_utf8(d).ok()?, 16).ok())
        .collect()
}

fn reply(result: Result<String, BuildError>) -> String {
    match result {
        Ok(text) => format!("ok\n{text}"),
        Err(e) => format!("error\n{e}"),
    }
}

/// The tables for a list of targets.
pub fn solve(request: &str) -> String {
    reply(builder(request).and_then(|b| Ok(b.solve_tables()?.to_string())))
}

/// Every match in `data`, as `position:target`. Rejects tables that fail the
/// library's own check.
pub fn scan(request: &str, data: &[u8]) -> String {
    reply(builder(request).and_then(|b| {
        let engine = b.build()?;
        let mut matches = Matches::new();
        let found = engine.find(data, &mut matches);
        let found = found
            .iter()
            .map(|m| format!("{}:{}", m.position, m.target.index()));
        Ok(found.collect::<Vec<_>>().join(" "))
    }))
}

/// Memory for a request. JavaScript fills it; `call` frees it.
#[unsafe(no_mangle)]
pub extern "C" fn alloc(len: usize) -> *mut u8 {
    Box::into_raw(vec![0u8; len].into_boxed_slice()).cast()
}

/// Runs `solve` if `data_len` is `usize::MAX`, else `scan`. The input holds the
/// request, then the data. Returns address and length of the reply, which stays
/// valid until the next call.
///
/// # Safety
/// `input` comes from `alloc(request_len + data_len)`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn call(input: *mut u8, request_len: usize, data_len: usize) -> u64 {
    static REPLY: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
    let solving = data_len == usize::MAX;
    let len = request_len + if solving { 0 } else { data_len };
    // SAFETY: `input` is a boxed slice of `len` bytes from `alloc`.
    let input = unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(input, len)) };
    let (request, data) = input.split_at(request_len);
    let request = String::from_utf8_lossy(request);
    let mut reply = REPLY.lock().unwrap();
    *reply = if solving {
        solve(&request)
    } else {
        scan(&request, data)
    };
    (reply.as_ptr() as u64) << 32 | reply.len() as u64
}
