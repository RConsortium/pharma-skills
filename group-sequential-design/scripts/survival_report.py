"""Render and validate the survival-v1 Word tables against verified results."""
import json
import math
import sys
from pathlib import Path

from docx import Document
from docx.shared import Inches, Pt


def as_list(x):
    return x if isinstance(x, list) else [x]


def tables(r):
    s = r["spec"]
    prefix = r["endpoints"].lower() + "_"
    looks = list(range(len(s["events"])))
    labels = [f"IA{i + 1}" for i in looks[:-1]] + ["FA"]
    fut = r["futility"]
    rule = "None" if fut is None else f"Nonbinding Hwang-Shih-DeCani, gamma {fut:g}"
    yield "Design assumptions", [
        ["Parameter", "Value"],
        ["Setting", r["disease_setting"]], ["Endpoint", r["endpoints"]],
        ["Participants", f'{r["total_N"]} (1:1)'],
        ["Control median", f'{math.log(2) / s["lambdaC"]:.2f} months'],
        ["Alternative hazard ratio", f'{s["hr"]:g}'],
        ["Monthly dropout hazard", f'{s["eta"]:.6g}'],
        ["One-sided alpha", f'{s["alpha"]:g}'], ["Efficacy spending", r["spending"]],
        ["Futility", rule], ["Target power", f'{r["power_target"]:.2%}'],
        ["Calculated power", f'{s["power"]:.2%}'],
        ["Accrual (patients/month)", ", ".join(
            f"{g:g} for {t:g} months" for g, t in zip(as_list(s["gamma"]), as_list(s["R"])))],
    ]
    yield "Projected analyses under the alternative", [
        ["Look", "Events", "Information", "Month", "After accrual (mo)"],
        *[[labels[i], str(s["events"][i]), f'{r[prefix+"info_frac"][i]:.2%}',
           f'{s["times"][i]:.2f}', f'{s["times"][i]-r["enroll_duration"]:.2f}'] for i in looks]]
    yield "Upper boundaries", [
        ["Look", "Z", "Nominal p", "Approx. HR", "Cum. alpha", "Cum. power"],
        *[[labels[i], f'{s["z_upper"][i]:.4f}', f'{r[prefix+"p_upper"][i]:.6f}',
           f'{r[prefix+"hr_upper"][i]:.4f}', f'{r[prefix+"cum_alpha"][i]:.6f}',
           f'{r[prefix+"cum_power"][i]:.2%}'] for i in looks]]
    if fut is not None:
        yield "Nonbinding futility", [["Look", "Lower Z", "Approx. HR"],
            *[[labels[i], f'{s["z_lower"][i]:.4f}', f'{r[prefix+"hr_lower"][i]:.4f}']
              for i in looks[:-1]]]
    yield f'Simulation verification ({r["n_sim"]:,} trials per hypothesis)', [
        ["Metric", "Calculated", "Simulated", "Tolerance", "Result"],
        *[[x["metric"], f'{x["calculated"]:.4f}', f'{x["simulated"]:.4f}',
           f'{x["tolerance"]:g} {x["unit"]}', "Pass" if x["pass"] else "Fail"]
          for x in r["verification"]["checks"]]]


def validate(out, r):
    s = r["spec"]
    prefix = r["endpoints"].lower() + "_"
    snapshot = r["verification"].get("design", {})
    if not snapshot or any(k not in r or r[k] != v for k, v in snapshot.items()):
        return ["Design changed since simulation. Run verification again."]
    expected = {"Type I error (H0)": 100 * s["alpha"], "Power (H1)": 100 * s["power"]}
    for i, events in enumerate(s["events"]):
        look = "FA" if i == len(s["events"]) - 1 else f"IA{i + 1}"
        expected[f"Events at {look}"] = events
        expected[f"Timing {look} (mo)"] = s["times"][i]
    for row in r["verification"]["checks"]:
        if row["hypothesis"] == r["endpoints"] and row["metric"] in expected:
            if abs(expected.pop(row["metric"]) - row["calculated"]) > 1e-6:
                return [f"Verification disagrees with design for {row['metric']}"]
    if expected:
        return ["Missing verification for " + ", ".join(expected)]
    fields = ["power", "events", "z_upper", "alpha"]
    if r["futility"] is not None:
        fields.append("z_lower")
    for field in fields:
        if r[prefix + field] != s[field]:
            return [f"Inconsistent {field} between design and simulation inputs"]
    if r["total_N"] != round(sum(g * t for g, t in zip(as_list(s["gamma"]), as_list(s["R"])))):
        return ["Enrollment differs from the accrual schedule"]
    doc = Document(out / "gsd_report.docx")
    actual = [[[c.text for c in row.cells] for row in t.rows] for t in doc.tables]
    if actual != [rows for _, rows in tables(r)]:
        return ["Word tables differ from verified design results. Regenerate the report."]
    return []


def render(out):
    r = json.loads((out / "gsd_results.json").read_text(encoding="utf-8"))
    if r["verification"]["all_pass"] is not True:
        sys.exit("Verification failed")
    doc = Document()
    section = doc.sections[0]
    section.left_margin = section.right_margin = Inches(.8)
    normal = doc.styles["Normal"]
    normal.font.name = "Calibri"
    normal.font.size = Pt(10)
    doc.add_heading(f'{r["endpoints"]} group sequential design', 0)
    doc.add_paragraph(r["disease_setting"])
    s = r["spec"]
    gap = 100 * (s["power"] - r["power_target"])
    doc.add_paragraph(f'Analytical power is {s["power"]:.2%} against a target of '
                      f'{r["power_target"]:.2%} ({gap:+.2f} percentage points).')
    for title, rows in tables(r):
        if title.startswith("Simulation"):
            doc.add_page_break()
        doc.add_heading(title, 2)
        table = doc.add_table(rows=0, cols=len(rows[0]))
        table.style = "Light Shading Accent 1"
        for values in rows:
            for cell, value in zip(table.add_row().cells, values):
                cell.text = value
    doc.add_heading("Design assessment", 2)
    key = r["endpoints"].lower() + "_"
    share = r[key + "cum_alpha"][0] / s["alpha"]
    benefit = r[key + "cum_power"][0]
    purpose = ""
    if "Fleming" in r["spending"]:
        purpose = "Conservative early spending preserves alpha for later looks but requires stronger early evidence. "
    elif "Pocock" in r["spending"]:
        purpose = "Front-loaded spending favors early efficacy decisions but tightens the final test. "
    doc.add_paragraph(
        f"{purpose}The first look spends {share:.1%} of the one-sided alpha budget. "
        f"At HR {s['hr']:g}, the chance of stopping for efficacy then is {benefit:.1%}, "
        f"potentially saving {s['times'][-1] - s['times'][0]:.1f} projected months. "
        f"The final nominal p cutoff is {r[key + 'p_upper'][-1]:.5f}."
    )
    if r["futility"] is not None:
        doc.add_paragraph("The committee may continue despite a futility signal. "
                          "Doing so can preserve a chance of benefit but prolong an ineffective trial.")
    doc.add_heading("Interpretation", 2)
    doc.add_paragraph("Event counts trigger the analyses. Calendar projections assume exponential "
                      "survival, independent dropout and the planned enrollment rates. Slower accrual "
                      "or fewer events will delay the analyses. Hazard ratio thresholds are approximate.")
    if r["futility"] is not None:
        doc.add_paragraph("Power includes stopping for futility. Type I error is evaluated without "
                          "futility stopping because the lower boundary is nonbinding.")
    doc.save(out / "gsd_report.docx")


if __name__ == "__main__":
    render(Path(sys.argv[1]))
