//! VENTURA: canonicalises the way Apple's Metal compiler 31001 (macOS 13) leaves a `sampler` value in AIR when a shader
//! selects between a constexpr sampler and a sampler argument. macOS 13's QuartzCore uber fragment shaders
//! (fixed_frag_lph_cph, fixed_frag_lph_cpf, fixed_frag_lpf_cpf) contain, per image sampler:
//!
//! ```text
//! @__air_sampler_state = internal addrspace(2) constant i64 -9188470239253757879, align 8
//! @_ZL14unused_sampler = internal unnamed_addr constant %"struct.metal::sampler" { ptr addrspace(2) @__air_sampler_state }, align 8
//!   %37 = alloca ptr addrspace(2), align 8
//!   store ptr addrspace(2) %34, ptr %37, align 8                      ; %34 = the sampler argument
//!   %227 = bitcast ptr %37 to ptr
//!   %228 = select i1 %144, ptr @_ZL14unused_sampler, ptr %227        ; pointer to a sampler OBJECT in memory
//!   %229 = getelementptr inbounds %"struct.metal::sampler", ptr %228, i64 0, i32 0
//!   %230 = load ptr addrspace(2), ptr %229, align 8                   ; the sampler handle
//! ```
//!
//! The translator's native emitter refuses the struct global ("unsupported global initializer Struct([... Global(
//! "@__air_sampler_state")]) for Named("%\"struct.metal::sampler\"")"), which aborted WindowServer on its first
//! textured draw. The newer compiler (the form the translator already handles) keeps the handle in a register:
//!
//! ```text
//!   %230 = select i1 %144, ptr addrspace(2) @__air_sampler_state, ptr addrspace(2) %34
//! ```
//!
//! This pass rewrites the first form into the second, textually, before anything else looks at the module: the load is
//! replaced by a select of the two handles (or the handle itself when there is no select), and the alloca, store,
//! bitcast, pointer select, getelementptr and the struct global are removed once nothing else refers to them. A module
//! without such a global is returned untouched (borrowed). Anything that does not match exactly is left as it was, so
//! the worst case is the refusal that existed before.
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};

const HOLDER_TY: &str = "%\"struct.metal::sampler\"";

fn is_ident_char(c: u8) -> bool { c.is_ascii_alphanumeric() || c == b'_' || c == b'.' || c == b'$' || c == b'-' }

/// occurrences of `name` (like "%37" or "@_ZL14unused_sampler") as a whole token in `text`
fn count_token(text: &str, name: &str) -> usize {
    let (b, n) = (text.as_bytes(), name.as_bytes());
    let mut count = 0; let mut i = 0;
    while let Some(p) = text[i..].find(name) {
        let s = i + p; let e = s + n.len();
        if e >= b.len() || !is_ident_char(b[e]) { count += 1; }
        i = e;
    }
    count
}

/// "%x = <rest>" -> ("%x", "<rest>")
fn split_def(line: &str) -> Option<(&str, &str)> {
    let t = line.trim_start();
    if !t.starts_with('%') { return None; }
    let (name, rest) = t.split_once(" = ")?;
    if name.contains(' ') { return None; }
    Some((name, rest))
}

pub fn canon(ll: &str) -> Cow<'_, str> {
    if !ll.contains("constant %\"struct.metal::sampler\" {") { return Cow::Borrowed(ll); }
    // 1. holder globals: @G = ... constant %"struct.metal::sampler" { ptr addrspace(2) @S }
    let mut holders: HashMap<String, String> = HashMap::new();
    for line in ll.lines() {
        if !line.starts_with('@') { continue; }
        let Some((name, rest)) = line.split_once(" = ") else { continue };
        let pat = format!("constant {HOLDER_TY} {{ ptr addrspace(2) ");
        let Some(p) = rest.find(&pat) else { continue };
        let tail = &rest[p + pat.len()..];
        let Some(end) = tail.find(" }") else { continue };
        let state = tail[..end].trim();
        if state.starts_with('@') && !state.contains(' ') { holders.insert(name.to_string(), state.to_string()); }
    }
    if holders.is_empty() { return Cow::Borrowed(ll); }

    let lines: Vec<&str> = ll.lines().collect();
    let mut out: Vec<String> = Vec::with_capacity(lines.len());
    let mut i = 0; let mut changed = false;
    while i < lines.len() {
        if !lines[i].starts_with("define ") { out.push(lines[i].to_string()); i += 1; continue; }
        // one function: lines[i] .. the closing "}"
        let start = i; let mut end = i + 1;
        while end < lines.len() && lines[end] != "}" { end += 1; }
        let body: Vec<&str> = lines[start..(end + 1).min(lines.len())].to_vec();
        let (new_body, did) = canon_function(&body, &holders);
        changed |= did;
        out.extend(new_body);
        i = (end + 1).min(lines.len());
    }
    if !changed { return Cow::Borrowed(ll); }
    // 3. holder globals nothing refers to any more
    let joined = out.join("\n");
    let dead: Vec<&String> = holders.keys().filter(|g| count_token(&joined, g) == 1).collect();
    let mut text = String::with_capacity(joined.len() + 1);
    for line in joined.lines() {
        if line.starts_with('@') && dead.iter().any(|g| line.starts_with(&format!("{g} = "))) { continue; }
        text.push_str(line); text.push('\n');
    }
    Cow::Owned(text)
}

fn canon_function(body: &[&str], holders: &HashMap<String, String>) -> (Vec<String>, bool) {
    // slots: %A = alloca ptr addrspace(2)      stored: slot -> the single value stored into it
    let mut slots: HashSet<&str> = HashSet::new();
    let mut stored: HashMap<&str, Option<&str>> = HashMap::new();
    let mut alias: HashMap<&str, &str> = HashMap::new();                 // bitcast ptr %A to ptr
    let mut psel: HashMap<&str, (&str, &str, &str)> = HashMap::new();    // %P = select i1 C, ptr X, ptr Y
    let mut gep: HashMap<&str, &str> = HashMap::new();                   // %Q = gep %"struct.metal::sampler", ptr %P, i64 0, i32 0
    for line in body {
        let t = line.trim_start();
        if let Some(rest) = t.strip_prefix("store ptr addrspace(2) ") {
            // store ptr addrspace(2) V, ptr %A, align 8
            if let Some((v, tail)) = rest.split_once(", ptr ") {
                let a = tail.split(',').next().unwrap_or("").trim();
                stored.entry(a).and_modify(|e| *e = None).or_insert(Some(v.trim()));
            }
            continue;
        }
        let Some((name, rest)) = split_def(line) else { continue };
        if rest.starts_with("alloca ptr addrspace(2)") { slots.insert(name); }
        else if let Some(r) = rest.strip_prefix("bitcast ptr ") { if let Some(src) = r.strip_suffix(" to ptr") { alias.insert(name, src.trim()); } }
        else if let Some(r) = rest.strip_prefix("select i1 ") {
            // C, ptr X, ptr Y   (plain ptr: pointers to sampler objects, not handles)
            let parts: Vec<&str> = r.split(", ").collect();
            if parts.len() == 3 { if let (Some(x), Some(y)) = (parts[1].strip_prefix("ptr "), parts[2].strip_prefix("ptr ")) {
                if !x.contains(' ') && !y.contains(' ') { psel.insert(name, (parts[0], x, y)); } } }
        }
        else if let Some(r) = rest.strip_prefix(&format!("getelementptr inbounds {HOLDER_TY}, ptr ")) {
            if let Some(base) = r.strip_suffix(", i64 0, i32 0") { gep.insert(name, base.trim()); }
        }
    }
    // the handle held by a sampler object: a holder global, or a slot with exactly one store
    let resolve_obj = |start: &str| -> Option<String> {
        let mut p: String = start.to_string();
        for _ in 0..4 {
            if let Some(s) = holders.get(p.as_str()) { return Some(s.clone()); }
            if slots.contains(p.as_str()) { return stored.get(p.as_str()).copied().flatten().map(|v| v.to_string()); }
            match alias.get(p.as_str()) { Some(n) => p = n.to_string(), None => return None }
        }
        None
    };
    // 2. rewrite the loads
    let mut new: Vec<String> = Vec::with_capacity(body.len());
    let mut subst: Vec<(String, String)> = Vec::new();     // %R -> handle, where the load disappears
    let mut did = false;
    for line in body {
        let mut emitted = false;
        if let Some((name, rest)) = split_def(line) {
            if let Some(r) = rest.strip_prefix("load ptr addrspace(2), ptr ") {
                let src = r.split(',').next().unwrap_or("").trim();
                let obj = gep.get(src).copied().unwrap_or(src);          // through the field-0 gep, or directly
                let touches_holder = gep.contains_key(src) || holders.contains_key(obj) || psel.contains_key(obj);
                if touches_holder {
                    if let Some((c, x, y)) = psel.get(obj) {
                        if let (Some(vx), Some(vy)) = (resolve_obj(x), resolve_obj(y)) {
                            let indent = &line[..line.len() - line.trim_start().len()];
                            new.push(format!("{indent}{name} = select i1 {c}, ptr addrspace(2) {vx}, ptr addrspace(2) {vy}"));
                            emitted = true; did = true;
                        }
                    } else if let Some(v) = resolve_obj(obj) {
                        subst.push((name.to_string(), v)); emitted = true; did = true;      // the load line is dropped
                    }
                }
            }
        }
        if !emitted { new.push(line.to_string()); }
    }
    if !did { return (body.iter().map(|s| s.to_string()).collect(), false); }
    // loads that became a plain handle: replace the register everywhere in this function
    for (r, v) in &subst {
        for l in new.iter_mut() { if count_token(l, r) > 0 { *l = replace_token(l, r, v); } }
    }
    // remove what is now unused: geps, pointer selects, bitcasts, then slots whose only uses are their alloca + stores
    let mut candidates: Vec<&str> = gep.keys().copied().chain(psel.keys().copied()).chain(alias.keys().copied()).collect();
    candidates.sort(); candidates.dedup();
    loop {
        let text = new.join("\n"); let mut removed = false;
        for c in &candidates {
            if count_token(&text, c) == 1 {
                let before = new.len();
                new.retain(|l| split_def(l).map(|(n, _)| n != *c).unwrap_or(true));
                removed |= new.len() != before;
            }
        }
        for s in &slots {
            let uses = count_token(&text, s);
            let stores = new.iter().filter(|l| { let t = l.trim_start(); t.starts_with("store ptr addrspace(2) ") && t.contains(&format!(", ptr {s},")) }).count();
            if uses > 0 && uses == 1 + stores {
                let before = new.len();
                new.retain(|l| {
                    let t = l.trim_start();
                    !(split_def(l).map(|(n, _)| n == *s).unwrap_or(false) || (t.starts_with("store ptr addrspace(2) ") && t.contains(&format!(", ptr {s},"))))
                });
                removed |= new.len() != before;
            }
        }
        if !removed { break; }
    }
    (new, true)
}

fn replace_token(line: &str, name: &str, with: &str) -> String {
    let b = line.as_bytes(); let mut out = String::with_capacity(line.len() + with.len()); let mut i = 0;
    while let Some(p) = line[i..].find(name) {
        let s = i + p; let e = s + name.len();
        out.push_str(&line[i..s]);
        if e >= b.len() || !is_ident_char(b[e]) { out.push_str(with); } else { out.push_str(name); }
        i = e;
    }
    out.push_str(&line[i..]);
    out
}

#[cfg(test)]
mod tests {
    use super::canon;
    const SRC: &str = "%\"struct.metal::sampler\" = type { ptr addrspace(2) }\n@__air_sampler_state = internal addrspace(2) constant i64 -9188470239253757879, align 8\n@_ZL14unused_sampler = internal unnamed_addr constant %\"struct.metal::sampler\" { ptr addrspace(2) @__air_sampler_state }, align 8\ndefine void @f(i1 %144, ptr addrspace(2) %34) {\n  %37 = alloca ptr addrspace(2), align 8\n  store ptr addrspace(2) %34, ptr %37, align 8\n  %227 = bitcast ptr %37 to ptr\n  %228 = select i1 %144, ptr @_ZL14unused_sampler, ptr %227\n  %229 = getelementptr inbounds %\"struct.metal::sampler\", ptr %228, i64 0, i32 0\n  %230 = load ptr addrspace(2), ptr %229, align 8\n  call void @use(ptr addrspace(2) %230)\n  ret void\n}\n";
    #[test] fn ventura_form_becomes_a_handle_select() {
        let o = canon(SRC);
        assert!(o.contains("  %230 = select i1 %144, ptr addrspace(2) @__air_sampler_state, ptr addrspace(2) %34\n"), "{o}");
        for gone in ["alloca", "store ", "bitcast", "getelementptr", "@_ZL14unused_sampler", "load "] { assert!(!o.contains(gone), "{gone} left in:\n{o}"); }
        assert!(o.contains("@__air_sampler_state = internal"));
    }
    #[test] fn other_modules_are_untouched() {
        let s = "@__air_sampler_state = internal addrspace(2) constant i64 1, align 8\ndefine void @f() {\n  ret void\n}\n";
        assert!(matches!(canon(s), std::borrow::Cow::Borrowed(_)));
    }
}
