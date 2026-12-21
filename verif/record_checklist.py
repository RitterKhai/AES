#!/usr/bin/env python3
"""Write the AES test plan and fill the checklist from oss-cad simulation logs.

Reads verif/build/{sv,cpp,tbl}_*/run.log and verif/build/selfcheck.log.
Rewrites TESTPLAN.md, TEST_CHECKLIST.md, and TEST_CHECKLIST.html next to
this script. Missing logs stay NOT RUN. A failing section is FAIL.
"""

from __future__ import annotations

import argparse
import html
import re
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build"

CORES = (
    ("enc128", "encrypt", 128),
    ("enc192", "encrypt", 192),
    ("enc256", "encrypt", 256),
    ("dec128", "decrypt", 128),
    ("dec192", "decrypt", 192),
    ("dec256", "decrypt", 256),
)

SV_ITEMS = (
    ("KAT", "Directed known-answer tests"),
    ("PIN", "FIPS 197 literal pin"),
    ("WALK", "Corners and walking bits"),
    ("RAND", "Random in-flight keys"),
)

CPP_ITEMS = (
    ("KAT", "Directed known-answer tests"),
    ("WALK", "Corners and walking bits"),
    ("RAND", "Random in-flight keys"),
)

TABLES = (
    ("sbox", "S-box, all 256 entries", ("enc128", "enc192", "enc256", "dec128", "dec192", "dec256")),
    ("inv_sbox", "Inverse S-box, all 256 entries", ("dec128", "dec192", "dec256")),
    ("rcon", "Rcon, all 16 selectors", ("enc128", "enc192", "enc256", "dec128", "dec192", "dec256")),
)


def classify_sv(title: str) -> str | None:
    t = title.lower()
    if t.startswith("directed"):
        return "KAT"
    if "fips-197" in t:
        return "PIN"
    if t.startswith("corner"):
        return "WALK"
    if t.startswith("randomized"):
        return "RAND"
    return None


def classify_cpp(title: str) -> str | None:
    t = title.lower()
    if t.startswith("directed"):
        return "KAT"
    if t.startswith("corner"):
        return "WALK"
    if t.startswith("randomized"):
        return "RAND"
    return None


def parse_sections(text: str, classify) -> dict[str, dict]:
    found: dict[str, dict] = {}
    checks = mismatches = None
    for line in text.splitlines():
        sec = re.match(r"^\s{2}(.+?)(?::|\s{2,})\s*(PASS|FAIL)\b(.*)$", line)
        if sec:
            key = classify(sec.group(1).strip())
            if key:
                found[key] = {
                    "status": sec.group(2),
                    "title": sec.group(1).strip(),
                    "extra": sec.group(3).strip(),
                }
            continue
        total = re.search(r"(\d+) checks, (\d+) mismatches", line)
        if total:
            checks = int(total.group(1))
            mismatches = int(total.group(2))
    return {"sections": found, "checks": checks, "mismatches": mismatches, "present": True}


def read_log(path: Path) -> str | None:
    if not path.is_file():
        return None
    return path.read_text(errors="replace")


def core_result(build_name: str, classify) -> dict:
    text = read_log(BUILD / build_name / "run.log")
    if text is None:
        return {"present": False, "sections": {}, "checks": None, "mismatches": None}
    parsed = parse_sections(text, classify)
    if parsed["checks"] is not None and parsed["mismatches"] == 0 and all(
        s["status"] == "PASS" for s in parsed["sections"].values()
    ):
        parsed["summary"] = "PASS"
    elif parsed["present"] and (parsed["mismatches"] or any(s["status"] == "FAIL" for s in parsed["sections"].values())):
        parsed["summary"] = "FAIL"
    elif parsed["sections"] or parsed["checks"] is not None:
        parsed["summary"] = "PASS" if parsed["mismatches"] in (0, None) else "FAIL"
    else:
        parsed["summary"] = "FAIL"
    return parsed


def selfcheck() -> dict:
    text = read_log(BUILD / "selfcheck.log")
    if text is None:
        return {"status": "NOT RUN", "detail": "verif/build/selfcheck.log is absent"}
    if "REFERENCE MODEL VALIDATED" in text and re.search(r"VALIDATED \(0 failures\)", text):
        return {"status": "PASS", "detail": "REFERENCE MODEL VALIDATED (0 failures)"}
    if "REFERENCE MODEL INVALID" in text:
        return {"status": "FAIL", "detail": "REFERENCE MODEL INVALID"}
    return {"status": "FAIL", "detail": "self-check log has no validation marker"}


def table_result(tag: str, prim: str) -> dict:
    path = BUILD / f"tbl_{tag}_{prim}" / "run.log"
    text = read_log(path)
    if text is None:
        return {"status": "NOT RUN", "detail": "log absent"}
    wrong = re.findall(r"(\d+) wrong", text)
    if not wrong:
        return {"status": "FAIL", "detail": "no result line in log"}
    bad = sum(int(n) for n in wrong)
    if bad == 0:
        line = next((ln.strip() for ln in text.splitlines() if "wrong" in ln), "0 wrong")
        return {"status": "PASS", "detail": line}
    return {"status": "FAIL", "detail": f"{bad} wrong entries"}


def verilator_version() -> str:
    for tag, _, _ in CORES:
        text = read_log(BUILD / f"sv_{tag}" / "run.log")
        if not text:
            continue
        match = re.search(r"Verilator\s+([0-9][^;\s]*)", text)
        if match:
            return f"Verilator {match.group(1)}"
    return "Verilator (version not recorded in the logs)"


def evidence_time() -> str:
    logs = list(BUILD.glob("*/run.log")) + list(BUILD.glob("selfcheck.log"))
    if not logs:
        return "no simulation logs"
    newest = max(logs, key=lambda p: p.stat().st_mtime)
    stamp = datetime.fromtimestamp(newest.stat().st_mtime).strftime("%Y-%m-%d %H:%M")
    return f"{stamp} (newest log {newest.relative_to(ROOT)})"


def log_row(ident: str, suite: str, config: str, test: str, path: Path, markers: tuple[str, ...]) -> dict:
    text = read_log(path)
    rel = path.relative_to(ROOT)
    if text is None:
        return {"id": ident, "suite": suite, "config": config, "test": test,
                "status": "NOT RUN", "detail": f"{rel} is absent"}
    missing = [m for m in markers if m not in text]
    if missing:
        return {"id": ident, "suite": suite, "config": config, "test": test,
                "status": "FAIL", "detail": f"missing {', '.join(missing)} in {rel}"}
    headline = next((ln.strip() for ln in text.splitlines() if markers[0] in ln), markers[0])
    return {"id": ident, "suite": suite, "config": config, "test": test,
            "status": "PASS", "detail": headline}


def detail_of(section: dict | None, fallback: str) -> str:
    if not section:
        return fallback
    extra = section.get("extra") or ""
    title = section["title"]
    return f"{title}{(' ' + extra) if extra else ''}"


def collect() -> dict:
    sv = {tag: core_result(f"sv_{tag}", classify_sv) for tag, _, _ in CORES}
    cpp = {tag: core_result(f"cpp_{tag}", classify_cpp) for tag, _, _ in CORES}
    tables = {
        (tag, prim): table_result(tag, prim)
        for prim, _, tags in TABLES
        for tag in tags
    }
    return {"sv": sv, "cpp": cpp, "tables": tables, "model": selfcheck()}


def summarize(rows: list[dict]) -> dict[str, int]:
    counts = {"PASS": 0, "FAIL": 0, "NOT RUN": 0, "N/A": 0}
    for row in rows:
        counts[row["status"]] = counts.get(row["status"], 0) + 1
    return counts


def checklist_rows(data: dict) -> list[dict]:
    rows: list[dict] = []
    model = data["model"]
    rows.append({
        "id": "REF-MODEL",
        "suite": "C++ model",
        "config": "all key sizes",
        "test": "Reference model against published FIPS 197 and SP 800-38A literals",
        "status": model["status"],
        "detail": model["detail"],
    })
    for tag, direction, bits in CORES:
        parsed = data["sv"][tag]
        for key, label in SV_ITEMS:
            if not parsed["present"]:
                status, detail = "NOT RUN", f"verif/build/sv_{tag}/run.log is absent"
            else:
                section = parsed["sections"].get(key)
                if section is None:
                    status, detail = "FAIL", "section missing from the log"
                else:
                    status = section["status"]
                    detail = detail_of(section, "")
            rows.append({
                "id": f"SV-{tag}-{key}",
                "suite": "SV whitebox",
                "config": f"{direction} AES-{bits}",
                "test": label,
                "status": status,
                "detail": detail,
            })
        if not parsed["present"]:
            sum_status, sum_detail = "NOT RUN", "core was not simulated"
        elif parsed["checks"] is None:
            sum_status, sum_detail = "FAIL", "no check total in the log"
        else:
            sum_status = "PASS" if parsed["mismatches"] == 0 else "FAIL"
            sum_detail = f"{parsed['checks']} checks, {parsed['mismatches']} mismatches"
        rows.append({
            "id": f"SV-{tag}-SUM",
            "suite": "SV whitebox",
            "config": f"{direction} AES-{bits}",
            "test": "Core total, every occupied pipeline stage",
            "status": sum_status,
            "detail": sum_detail,
        })

    for tag, direction, bits in CORES:
        parsed = data["cpp"][tag]
        for key, label in CPP_ITEMS:
            if not parsed["present"]:
                status, detail = "NOT RUN", f"verif/build/cpp_{tag}/run.log is absent"
            else:
                section = parsed["sections"].get(key)
                if section is None:
                    status, detail = "FAIL", "section missing from the log"
                else:
                    status = section["status"]
                    detail = detail_of(section, "")
            rows.append({
                "id": f"CPP-{tag}-{key}",
                "suite": "C++ black box",
                "config": f"{direction} AES-{bits}",
                "test": label,
                "status": status,
                "detail": detail,
            })
        if not parsed["present"]:
            sum_status, sum_detail = "NOT RUN", "core was not simulated"
        elif parsed["checks"] is None:
            sum_status, sum_detail = "FAIL", "no check total in the log"
        else:
            sum_status = "PASS" if parsed["mismatches"] == 0 else "FAIL"
            sum_detail = f"{parsed['checks']} checks, {parsed['mismatches']} mismatches"
        rows.append({
            "id": f"CPP-{tag}-SUM",
            "suite": "C++ black box",
            "config": f"{direction} AES-{bits}",
            "test": "Core total, final result and echoed inputs",
            "status": sum_status,
            "detail": sum_detail,
        })

    for prim, label, tags in TABLES:
        for tag in tags:
            direction = "encrypt" if tag.startswith("enc") else "decrypt"
            bits = int(tag[-3:])
            result = data["tables"][(tag, prim)]
            rows.append({
                "id": f"TBL-{tag}-{prim}",
                "suite": "Primitive tables",
                "config": f"{direction} AES-{bits}",
                "test": label,
                "status": result["status"],
                "detail": result["detail"],
            })

    rows.append(log_row(
        "OUT-PRIM", "Algebraic primitives", "all six cores",
        "S-box, GF multiply, polynomial shift, and round transforms",
        BUILD / "primitives" / "run.log",
        ("PRIMITIVES_PASS",),
    ))
    rows.append(log_row(
        "OUT-PROTO", "Protocol model", "all six cores",
        "Independent valid/ready model, reset, stall, throughput, and exhaustive control bins",
        BUILD / "protocol" / "run.log",
        ("MATRIX_PASS", "CONTROL_PASS"),
    ))
    rows.append(log_row(
        "OUT-MUT", "Mutation tests", "encrypt AES-128 fault copies",
        "Stall, early valid, echo, round-key, and corrupted-oracle faults must fail",
        BUILD / "mutations" / "summary.log",
        ("MUTATIONS_PASS", "ignore_stall", "early_valid", "corrupt_echo", "wrong_round_key", "bad_oracle"),
    ))
    return rows


def plan_markdown() -> str:
    return """# AES test plan

This plan is what `verif/sim_oss_cad.sh` is accountable for. The filled execution record is `TEST_CHECKLIST.md` and `TEST_CHECKLIST.html`, rewritten from the simulation logs at the end of every flow run.

## Objective

Show that each `aes_top` configuration implements FIPS 197 Cipher or InvCipher, keeps the valid/ready pipeline coherent while several keys are in flight, and echoes the block and key that produced each result.

## Configurations

| Tag | Direction | Key | Rounds | Latency |
|---|---|---:|---:|---:|
| enc128 | encrypt | 128 | 10 | 11 cycles |
| enc192 | encrypt | 192 | 12 | 13 cycles |
| enc256 | encrypt | 256 | 14 | 15 cycles |
| dec128 | decrypt | 128 | 10 | 11 cycles |
| dec192 | decrypt | 192 | 12 | 13 cycles |
| dec256 | decrypt | 256 | 14 | 15 cycles |

Every bench instantiates `aes_top`, so the parameter select and the port map are on the path under test. A SystemVerilog build compiles all six trees because the whitebox path `dut.g_core.u_core` resolves through the last generate arm.

## How to run

```sh
./verif/sim_oss_cad.sh sv 64
./verif/sim_oss_cad.sh cpp 64
./verif/sim_oss_cad.sh tables
./verif/sim_oss_cad.sh all 64
```

`64` is the random-block count per core, added on top of the directed vectors. The default mode is `sv`. Each run leaves logs under `verif/build/` and refreshes the checklist from those logs, including results from an earlier mode that was not repeated.

Simulator: oss-cad-suite Verilator, selected by `OSS_CAD_SUITE` or `~/Downloads/oss-cad-suite`.

## Pass criteria

A checklist row is PASS only when its log says so. A missing log is NOT RUN. A missing section inside a log that does exist is FAIL. The core total is PASS only when the mismatch count is 0.

| ID | Stimulus | Oracle | What must be true |
|---|---|---|---|
| REF-MODEL | Published FIPS 197 Appendix A/B values and SP 800-38A ECB vectors, both directions | The literals in the standard | `cpp/selfcheck` prints `REFERENCE MODEL VALIDATED (0 failures)` before any RTL result is trusted |
| SV-*-KAT | ECB vectors from SP 800-38A, plus the FIPS 197 Appendix B example on AES-128. AES-128 decrypt also includes Appendix C.1. Full throughput | Algebraic model in `aes_ref_pkg.sv`, with AES-128 words overwritten by published literals where the bench pins them | Section result PASS. Final block, echoed block, and echoed key match |
| SV-*-PIN | One block per core. AES-128 encrypt pins Appendix A.1 keys and Appendix B states; AES-128 decrypt pins Appendix A.1 keys. AES-192 pins Appendix A.2 round keys 1 and 12. AES-256 pins Appendix A.3 round keys 1 and 14 | Those literals, not the model | Pinned words match the RTL pipeline |
| SV-*-WALK | All-zero, all-one, and the two mixed extremes. One hot bit walked across the key, then across the block. `out_ready` low one cycle in three | Algebraic model, whitebox on every occupied stage | Section result PASS while the pipe is stalled and released |
| SV-*-RAND | `NRAND` fresh key and block pairs, `out_ready` held high, so different keys share the pipe | Algebraic model. Every occupied stage: round state, every round key, echoed block, echoed key | Section result PASS and the core mismatch count is 0 |
| SV-*-SUM | The whole SV run for that core | Same | `0 mismatches` |
| CPP-*-KAT | Same published vectors as the SV KATs. Black box: result and echoes only | C++ algebraic model, after REF-MODEL has passed | Section result PASS |
| CPP-*-WALK | Same corners and walking bits, with the same backpressure pattern | C++ model, at the output handshake | Section result PASS |
| CPP-*-RAND | Same generator family, full throughput | C++ model, at the output handshake | Section result PASS |
| CPP-*-SUM | The whole C++ run for that core | Same | `0 mismatches` |
| TBL-*-sbox | All 256 byte values | Algebraic S-box | `0 wrong` |
| TBL-*-inv_sbox | All 256 byte values. Decrypt cores only | Algebraic inverse S-box | `0 wrong` |
| TBL-*-rcon | All 16 selectors | `xtime` powers; zero outside 1..10 | `0 wrong` |
| OUT-PRIM | Every S-box entry, all 65,536 GF products, all polynomial shifts, and the position-sensitive transform set in `tb_primitives.sv` | Algebraic model | Log contains `PRIMITIVES_PASS` |
| OUT-PROTO | OpenSSL ECB vectors, asynchronous reset at every occupancy, a 64-cycle stall, 128 cycles of full throughput, and every valid-bit pattern crossed with `in_valid` and `out_ready` | File answers, not the RTL. The scoreboard does not advance from DUT control signals | Log contains `MATRIX_PASS` and `CONTROL_PASS` for every core |
| OUT-MUT | Four edited copies of `aes_encrypt_128` (stall ignored, valid one stage early, echo flipped, wrong final round key) plus one flipped expected answer. Production RTL is not modified | Each copy must `$fatal` with its diagnostic, and must not print `MATRIX_PASS` | Log contains `MUTATIONS_PASS` and all five fault names |

## Evidence

The recorder reads:

| Log | Produced by |
|---|---|
| `verif/build/selfcheck.log` | C++ reference self-check |
| `verif/build/sv_<tag>/run.log` | SystemVerilog bench |
| `verif/build/cpp_<tag>/run.log` | C++ streaming bench |
| `verif/build/tbl_<tag>_<prim>/run.log` | `tables` mode |
| `verif/build/primitives/run.log` | `tb_primitives.sv` |
| `verif/build/protocol/run.log` | `tb_protocol.sv` with `+EXHAUSTIVE` |
| `verif/build/mutations/summary.log` | Verilator mutation check |

Do not edit the checklist by hand. Re-run the flow, or run `python3 verif/record_checklist.py` after the logs are already on disk.
"""


def checklist_markdown(rows: list[dict], version: str, when: str) -> str:
    counts = summarize(rows)
    lines = [
        "# AES test checklist",
        "",
        f"Filled from simulation logs. Simulator: {version}. Evidence time: {when}.",
        "",
        f"PASS {counts['PASS']} · FAIL {counts['FAIL']} · NOT RUN {counts['NOT RUN']} · N/A {counts['N/A']}",
        "",
        "The plan for each row is `TESTPLAN.md`. This file is regenerated by `verif/sim_oss_cad.sh`.",
        "",
        "| ID | Suite | Configuration | Test | Result | Evidence |",
        "|---|---|---|---|---|---|",
    ]
    for row in rows:
        lines.append(
            "| {id} | {suite} | {config} | {test} | {status} | {detail} |".format(
                **{k: str(row[k]).replace("|", "/") for k in ("id", "suite", "config", "test", "status", "detail")}
            )
        )
    lines.append("")
    return "\n".join(lines)


def checklist_html(rows: list[dict], version: str, when: str) -> str:
    counts = summarize(rows)
    groups: list[tuple[str, list[dict]]] = []
    for row in rows:
        if not groups or groups[-1][0] != row["suite"]:
            groups.append((row["suite"], []))
        groups[-1][1].append(row)
    body: list[str] = []
    for suite, group in groups:
        body.append(f"<h2>{html.escape(suite)}</h2>")
        body.append("<table><thead><tr><th>ID</th><th>Configuration</th><th>Test</th><th>Result</th><th>Evidence</th></tr></thead><tbody>")
        for row in group:
            cls = {"PASS": "pass", "FAIL": "fail", "NOT RUN": "open", "N/A": "na"}[row["status"]]
            body.append(
                "<tr>"
                f"<td><code>{html.escape(row['id'])}</code></td>"
                f"<td>{html.escape(row['config'])}</td>"
                f"<td>{html.escape(row['test'])}</td>"
                f"<td class='{cls}'>{html.escape(row['status'])}</td>"
                f"<td>{html.escape(row['detail'])}</td>"
                "</tr>"
            )
        body.append("</tbody></table>")

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>AES test checklist</title>
<style>
  :root {{ color-scheme: light; }}
  body {{ margin: 0; background: #f6f5f2; color: #1c1915;
    font: 16px/1.5 "Iowan Old Style", Palatino, Georgia, serif; }}
  main {{ max-width: 980px; margin: 0 auto; padding: 36px 24px 64px; }}
  h1 {{ font-size: 32px; font-weight: 600; margin: 0 0 8px; }}
  h2 {{ font-size: 20px; margin: 32px 0 8px; }}
  p {{ color: #3d3832; }}
  a {{ color: #1f4e45; }}
  code {{ font-family: ui-monospace, Menlo, Consolas, monospace; font-size: 0.86em; }}
  .counts {{ display: flex; gap: 16px; margin: 16px 0 8px; }}
  .counts div {{ background: #fffcf7; border: 1px solid #e2ddd4; padding: 10px 14px; min-width: 88px; }}
  .counts strong {{ display: block; font-size: 22px; }}
  .counts span {{ color: #5c564c; font-size: 13px; }}
  table {{ width: 100%; border-collapse: collapse; background: #fffcf7; font-size: 14.5px; }}
  th, td {{ text-align: left; padding: 8px 10px; border-bottom: 1px solid #e2ddd4; vertical-align: top; }}
  th {{ font-size: 12px; letter-spacing: 0.04em; text-transform: uppercase; color: #5c564c; }}
  td.pass {{ color: #1d5c38; font-weight: 600; }}
  td.fail {{ color: #8d1d18; font-weight: 600; }}
  td.open {{ color: #8a4b12; font-weight: 600; }}
  td.na {{ color: #5c564c; }}
</style>
</head>
<body>
<main>
  <p>Filled execution record. Plan: <a href="TESTPLAN.md">TESTPLAN.md</a>.</p>
  <h1>AES test checklist</h1>
  <p>{html.escape(version)}. Evidence time: {html.escape(when)}.</p>
  <div class="counts">
    <div><strong>{counts['PASS']}</strong><span>PASS</span></div>
    <div><strong>{counts['FAIL']}</strong><span>FAIL</span></div>
    <div><strong>{counts['NOT RUN']}</strong><span>NOT RUN</span></div>
    <div><strong>{counts['N/A']}</strong><span>N/A</span></div>
  </div>
  {''.join(body)}
</main>
</body>
</html>
"""


def write_all() -> int:
    data = collect()
    rows = checklist_rows(data)
    version = verilator_version()
    when = evidence_time()
    (ROOT / "TESTPLAN.md").write_text(plan_markdown())
    (ROOT / "TEST_CHECKLIST.md").write_text(checklist_markdown(rows, version, when))
    (ROOT / "TEST_CHECKLIST.html").write_text(checklist_html(rows, version, when))
    counts = summarize(rows)
    print(
        f"checklist: PASS {counts['PASS']}  FAIL {counts['FAIL']}  "
        f"NOT RUN {counts['NOT RUN']}  N/A {counts['N/A']}"
    )
    print(f"wrote {ROOT / 'TESTPLAN.md'}")
    print(f"wrote {ROOT / 'TEST_CHECKLIST.md'}")
    print(f"wrote {ROOT / 'TEST_CHECKLIST.html'}")
    return 1 if counts["FAIL"] else 0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    raise SystemExit(write_all())


if __name__ == "__main__":
    main()
