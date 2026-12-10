# Investigation Report: `$fwd` Variable Error at Line 347

**Date:** 2026-11-19  
**Script:** `C:\Dev\LifeFlow\scripts\start-lifeflow.ps1`  
**Error:** `The variable '$fwd' cannot be retrieved because it has not been set.`  
**Reported location:** line 347  

---

## Summary (Answer First)

The root cause is **not** the arrow character on line 347. The arrow fix was entirely misdirected.

The real cause is a **mojibake sequence on line 307** (the deployment-wait `Write-Warn` message) that embeds a **Unicode RIGHT DOUBLE QUOTATION MARK (U+201D, `"`)** inside a double-quoted PowerShell string. PowerShell 5.1's tokenizer treats U+201D as a string-closing delimiter. This terminates the string on line 307 prematurely, which causes a **cascade of string-token misparsing** that swallows the entire port-forward section — including the `foreach ($fwd in $forwards)` keyword at line 342 — as raw string content. The foreach loop is never parsed as a loop. When execution reaches line 347 (`Write-Info "Port-forwarding $($fwd.label)..."`), `$fwd` has never been assigned, and `Set-StrictMode -Version Latest` raises the error.

The same U+201D sequence is present on line 344 (the port-forward `Write-Warn`), but that line never executes because the loop itself does not exist.

This bug has been present in **every version** of the script from the first backup onward.

---

## Evidence

### 1. Exact Lines 320–365 (verbatim, current file)

```
320: # Kill any stale pf processes from a previous run
321: if (Test-Path $PidFile) {
322:     Get-Content $PidFile | ForEach-Object {
323:         $pid_ = [int]$_
324:         $proc = Get-Process -Id $pid_ -ErrorAction SilentlyContinue
325:         if ($proc) {
326:             Write-Info "Stopping stale port-forward PID $pid_"
327:             Stop-Process -Id $pid_ -Force -ErrorAction SilentlyContinue
328:         }
329:     }
330:     Remove-Item $PidFile -Force
331: }
332: 
333: $pids = @()
334: 
335: $forwards = @(
336:     @{ svc = 'service/lifeflow';    ns = 'lifeflow';   local = 3001; remote = 3001; label = 'LifeFlow App' },
337:     @{ svc = 'service/prometheus';  ns = 'monitoring'; local = 9090; remote = 9090; label = 'Prometheus'   },
338:     @{ svc = 'service/alertmanager';ns = 'monitoring'; local = 9093; remote = 9093; label = 'Alertmanager' },
339:     @{ svc = 'service/grafana';     ns = 'monitoring'; local = 3000; remote = 3000; label = 'Grafana'      }
340: )
341: 
342: foreach ($fwd in $forwards) {
343:     if (-not (Test-PortFree -Port $fwd.local)) {
344:         Write-Warn "Port $($fwd.local) already in use – skipping port-forward for $($fwd.label)"
345:         continue
346:     }
347:     Write-Info "Port-forwarding $($fwd.label): localhost:$($fwd.local) -> $($fwd.svc):$($fwd.remote)"
348:     $job = Start-Process -FilePath 'kubectl' `
349:         -ArgumentList "port-forward $($fwd.svc) $($fwd.local):$($fwd.remote) -n $($fwd.ns)" `
350:         -PassThru -WindowStyle Hidden
351:     $pids += $job.Id
352:     Start-Sleep -Seconds 1
353: }
354: 
355: $pids | Out-File -FilePath $PidFile -Encoding utf8
356: Write-Ok "Port-forwards started (PIDs saved to $PidFile)"
357: 
358: # ── 10. Summary ───────────────────────────────────────────────────────
359: Write-Step "10/10  Startup complete"
360: 
361: Write-Host ""
362: Write-Host ""
363: Write-Host "LifeFlow Platform - Access URLs" -ForegroundColor Cyan
364: Write-Host "LifeFlow   : http://localhost:3001" -ForegroundColor White
365: Write-Host "Grafana    : http://localhost:3000" -ForegroundColor White
```

*(Note: lines 344 and 356 contain mojibake in the displayed form; actual bytes shown below.)*

---

### 2. Complete `$forwards` Definition

Defined once at line 335–340. It is a literal array of four hashtables, assigned unconditionally. No other code references or modifies `$forwards` before the loop.

```powershell
$forwards = @(
    @{ svc = 'service/lifeflow';    ns = 'lifeflow';   local = 3001; remote = 3001; label = 'LifeFlow App' },
    @{ svc = 'service/prometheus';  ns = 'monitoring'; local = 9090; remote = 9090; label = 'Prometheus'   },
    @{ svc = 'service/alertmanager';ns = 'monitoring'; local = 9093; remote = 9093; label = 'Alertmanager' },
    @{ svc = 'service/grafana';     ns = 'monitoring'; local = 3000; remote = 3000; label = 'Grafana'      }
)
```

**However:** this code is never reached by the runtime — see Section 5.

---

### 3. All `$fwd` References with Line Numbers

| Line | Context |
|------|---------|
| 342 | `foreach ($fwd in $forwards) {` — loop variable declaration |
| 343 | `if (-not (Test-PortFree -Port $fwd.local))` — loop body |
| 344 | `Write-Warn "Port $($fwd.local) already in use – skipping port-forward for $($fwd.label)"` — loop body |
| 347 | `Write-Info "Port-forwarding $($fwd.label): localhost:$($fwd.local) -> $($fwd.svc):$($fwd.remote)"` — loop body, **error fires here** |
| 349 | `-ArgumentList "port-forward $($fwd.svc) $($fwd.local):$($fwd.remote) -n $($fwd.ns)"` — loop body |

`$fwd` is used exclusively inside the foreach body. There is no reference to `$fwd` outside the loop.

---

### 4. `Set-StrictMode` Configuration

```
Line 26: Set-StrictMode -Version Latest
```

Set at the script's top level, script scope. Version `Latest` is the strictest setting: it raises a terminating error if any variable is read before being assigned. Because the foreach at line 342 is never parsed as a loop (see below), `$fwd` is never assigned when execution reaches line 347.

---

### 5. Root Cause: U+201D Terminates the String on Line 307

#### The offending line

Line 307 in the current file (also in every backup):

```
        Write-Warn "Deployment '$($d.name)' did not become ready within $($d.timeout)s — continuing anyway"
```

The displayed `—` is mojibake for an em-dash. Its UTF-8 byte sequence is:

```
C3 A2  E2 82 AC  E2 80 9D
 â       €         "
```

`E2 80 9D` encodes **U+201D RIGHT DOUBLE QUOTATION MARK (`"`)**.

PowerShell 5.1's tokenizer accepts U+201D as a valid closing delimiter for double-quoted strings, identical to the ASCII `"` (U+0022). This was confirmed directly:

```powershell
# Proof: PS tokenizer treats U+201D as a string terminator
$testCode = '$x = "Hello' + [char]0x201D + ' world'
$ast = [System.Management.Automation.Language.Parser]::ParseInput($testCode, [ref]$t, [ref]$e)
# Result: "Hello" becomes a complete string, 'world' becomes a separate unexpected-token error
```

#### The cascading parse failure

When the tokenizer encounters U+201D at column ~91 of line 307, it closes the double-quoted string there. The remaining text on that line (`continuing anyway"`) falls outside the string as bare code. Because the em-dash sequence appears in the middle of a Write-Warn call that the loop-body `if` block depends on for brace counting, the parser's brace matching goes wrong. A chain of "Generic" (unstructured) string tokens begins to form, consuming everything the parser cannot otherwise classify.

AST token analysis confirms this chain:

| Token | Start | End | Content (truncated) |
|-------|-------|-----|---------------------|
| `Generic` | L307:C103 | L309:C19 | `anyway"\n    } else {\n        Write-Ok '` |
| `Generic` | L309:C35 | L315:C38 | `Ready"\n    }\n}\n# node-exporter...` |
| `StringExpandable` | L315:C140 | L317:C5 | `" }\n# â"` |
| `Generic` | L317:C5 | L318:C17 | *(box-drawing chars)* |
| `Generic` | L318:C28 | L326:C33 | `port-forwards"\n# Kill any stale...` |
| **`Generic`** | **L326:C57** | **L344:C25** | `$pid_"\n... foreach ($fwd in $forwards) {\n    if (-not (Test-PortFree -Port $fwd.local)) {\n        Write-Warn "Port` |

The final spanning token (L326:C57 → L344:C25) consumes:

- Lines 335–340: the `$forwards` array definition  
- Line 342: `foreach ($fwd in $forwards) {` — **swallowed as string text, never parsed as a keyword**  
- Line 343: `if (-not (Test-PortFree -Port $fwd.local)) {` — also string text  
- Start of line 344: `Write-Warn "Port` — string text  

#### AST proof

A `Parser::ParseFile` call on the current file returns **zero parse errors** (PowerShell silently recovers) but only **4 foreach nodes**, none with variable `$fwd`:

```
foreach(ns)       lines 119–127
foreach(manifest) lines 234–281
foreach(f)        lines 285–285
foreach(d)        lines 303–353   ← deployment wait loop, misextended to 353
```

`foreach ($fwd in $forwards)` does **not exist** in the AST. The same result was reproduced identically on all four backup versions and the current file.

#### Why the arrow fix did not help

The previous fix replaced `→` on line 347 with `->`. Line 347 is `Write-Info "Port-forwarding …"`. That line is inside the port-forward `Generic` token and is never reached by the parser as executable code regardless of what character the arrow is. The fix was applied to a symptom description, not to the actual bug location.

---

### 6. The Same Sequence on Line 344

Line 344 also contains `C3 A2 E2 82 AC E2 80 9D`:

```
        Write-Warn "Port $($fwd.local) already in use — skipping port-forward for $($fwd.label)"
```

This would cause the string to terminate at the `"` (U+201D), leaving `skipping port-forward for $($fwd.label)"` as bare code. Because this line is already inside the string token from line 307's cascade, it never reaches the tokenizer as a code line and causes no additional damage in practice. However, once line 307 is fixed, line 344 will be tokenized and will then trigger its own string-termination problem, so it must be fixed at the same time.

---

### 7. Scope of the Problem Across All Versions

| File | Lines | Deployment-warn line | U+201D present |
|------|-------|----------------------|----------------|
| `start-lifeflow.ps1.bak` (earliest) | 331 | 264 | Yes |
| `start-lifeflow.ps1.bak-20261119-165846` | 366 | 299 | Yes |
| `start-lifeflow.ps1.bak_20261119_173036` | 374 | 307 | Yes |
| `start-lifeflow.ps1.bak_20261119_173659` | 374 | 307 | Yes |
| `start-lifeflow.ps1` (current) | 374 | 307 | **Yes** |

---

## Root Cause Statement

The `Write-Warn` on **line 307** contains the mojibake sequence `C3 A2 E2 82 AC E2 80 9D`, where `E2 80 9D` is the UTF-8 encoding of **U+201D RIGHT DOUBLE QUOTATION MARK**. PowerShell 5.1's tokenizer treats U+201D as a closing double-quote character. This terminates the string on line 307 early, which produces a chain of mis-tokenised `Generic` string tokens spanning lines 307–344 that consume the `foreach ($fwd in $forwards)` construct at line 342 as literal string text. The loop is therefore never compiled. When execution reaches line 347 (`Write-Info` referencing `$fwd`), no foreach loop has run and `$fwd` has never been assigned. With `Set-StrictMode -Version Latest` active, reading an unset variable is a terminating error.

The same character is on **line 344** and will produce its own tokenisation fault once line 307 is fixed.

The same character appears on many comment/box-drawing lines (7, 29, 63, 66, 86, 106, 116, 130, 161, 192, 291, 317, 358) but those are inside `#` comments and are harmless.

---

## Minimal Fix (do not apply — report only)

Replace the mojibake em-dash sequence with an ASCII hyphen-minus on the two affected string literals:

**Line 307** — change:

```powershell
Write-Warn "Deployment '$($d.name)' did not become ready within $($d.timeout)s â€" continuing anyway"
```

to:

```powershell
Write-Warn "Deployment '$($d.name)' did not become ready within $($d.timeout)s - continuing anyway"
```

**Line 344** — change:

```powershell
Write-Warn "Port $($fwd.local) already in use â€" skipping port-forward for $($fwd.label)"
```

to:

```powershell
Write-Warn "Port $($fwd.local) already in use - skipping port-forward for $($fwd.label)"
```

(Both substitutions replace the 7-byte mojibake sequence `C3 A2 E2 82 AC E2 80 9D` with a single ASCII `-` byte `2D`.)

**After the fix**, the port-forward `foreach` will parse correctly. No other changes are needed to the port-forward logic itself — the loop structure, `$forwards` definition, and `$fwd` usage on lines 342–353 are all correct.

**Parser verification command** (safe, no execution):

```powershell
$e = $null; $t = $null
$a = [System.Management.Automation.Language.Parser]::ParseFile(
    "C:\Dev\LifeFlow\scripts\start-lifeflow.ps1", [ref]$t, [ref]$e)
$a.FindAll({$args[0] -is [System.Management.Automation.Language.ForEachStatementAst]},$true) |
    ForEach-Object { "foreach(`$$($_.Variable.VariablePath.UserPath)) lines $($_.Extent.StartLineNumber)-$($_.Extent.EndLineNumber)" }
```

Expected output after fix (5 foreach nodes, including `$fwd`):

```
foreach($ns) lines 119-127
foreach($manifest) lines 234-281
foreach($f) lines 285-285
foreach($d) lines 303-311
foreach($fwd) lines 342-353
```

---

## Findings Not Applicable to the Root Cause

| Hypothesis tested | Result |
|-------------------|--------|
| `$forwards` could be `$null` or empty at runtime | Ruled out: literal `@(...)` with 4 entries; not modified before the loop |
| `continue` unsets `$fwd` under StrictMode | Ruled out: tested; $fwd retains last value after all-continue loop |
| Arrow character `→` on line 347 causes a parse error | Ruled out: arrow is cosmetic, inside a string literal, has no effect on parsing; U+2192 not present — the `→` is itself a different mojibake sequence |
| `Test-PortFree` throws and corrupts scope | Ruled out: `Get-NetTCPConnection -ErrorAction SilentlyContinue` returns `$null` safely for unused ports |
| Scope issue from `ForEach-Object` scriptblock at lines 322–329 | Ruled out: `$fwd` not referenced there; `$pid_` is the loop variable |
| File encoding (BOM) causes PowerShell 5.1 problems | Not the cause: file has valid UTF-8 BOM (EF BB BF); PowerShell handles this correctly |
