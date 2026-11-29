#!/bin/bash
# translator-ventura.sh -- VENTURA: adds the sampler canonicalisation (patches/ventura_sampler.rs) to the translator
# wrapper of the WTLIntelGfx checkout, writes patches/wtl-ventura-translator.patch, builds libnvmtl_translate.dylib for
# 13.0 into ~/src/XeGfx-build/xlate (the previous one is kept as libnvmtl_translate.dylib.pre-sampler) and runs the unit
# tests of the new module. BUILD ONLY; installing is phase7/install-userland.sh.
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; W=$HOME/src/WTLIntelGfx; X=$W/translator; O=$HOME/src/XeGfx-build/xlate; P=/opt/local/bin/python3.14
export PATH=$HOME/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin MACOSX_DEPLOYMENT_TARGET=13.0
cd "$W"; git checkout -q -- translator/wrapper/src/lib.rs; rm -f translator/wrapper/src/ventura_sampler.rs
cp "$H/../patches/ventura_sampler.rs" translator/wrapper/src/ventura_sampler.rs
$P - translator/wrapper/src/lib.rs <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
a = 'let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };'
n = s.count(a); assert n >= 8, n
s = s.replace(a, a + '\n    let ll_v13 = crate::ventura_sampler::canon(ll); let ll: &str = ll_v13.as_ref();   // VENTURA: Metal 31001 sampler form')
b = 'let ll=CStr::from_ptr(ll).to_str().map_err(|e|e.to_string())?;'
m = s.count(b); assert m >= 1, m
s = s.replace(b, b + '\n        let ll_v13 = crate::ventura_sampler::canon(ll); let ll: &str = ll_v13.as_ref();   // VENTURA')
s = s.replace('use metal2vulkan::passes::Stage;', 'use metal2vulkan::passes::Stage;\nmod ventura_sampler;   // VENTURA: see the module', 1)
open(p, 'w').write(s); print("entry points patched:", n + m)
PY
git add -N translator/wrapper/src/ventura_sampler.rs
{ echo "VENTURA: translator wrapper: every entry point that receives AIR text first runs ventura_sampler::canon, which turns"
  echo "the Metal 31001 (macOS 13) in-memory sampler object pattern into the register form the translator handles."
  echo "git apply in the WTLIntelGfx checkout."; git diff -- translator/wrapper/src; } > "$H/../patches/wtl-ventura-translator.patch"
[ -f "$O/libnvmtl_translate.dylib.pre-sampler" ] || cp -p "$O/libnvmtl_translate.dylib" "$O/libnvmtl_translate.dylib.pre-sampler"
cd "$X"
cargo test --release --manifest-path wrapper/Cargo.toml --target-dir "$O/target" --lib ventura_sampler 2>&1 | grep -E "^test |test result|error" | head -12
cargo build --release --manifest-path wrapper/Cargo.toml --target-dir "$O/target" > "$O/cargo-sampler.log" 2>&1 || { tail -30 "$O/cargo-sampler.log"; exit 4; }
D=$O/libnvmtl_translate.dylib
cp "$O/target/release/libnvmtl_translate.dylib" "$D"; strip -S "$D"; install_name_tool -id @rpath/libnvmtl_translate.dylib "$D" 2>/dev/null; codesign -f -s - "$D" 2>/dev/null
vtool -show-build "$D" | grep -E 'minos|sdk' | tr -s ' ' | tr '\n' ' '; echo; shasum -a 256 "$D" "$O/libnvmtl_translate.dylib.pre-sampler" | cut -c1-16,65-
