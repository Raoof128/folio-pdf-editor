# /// script
# requires-python = ">=3.11"
# dependencies = ["reportlab==4.4.5", "pillow==12.0.0", "charset-normalizer==3.4.4"]
# ///
"""Rebuild the synthetic trial PDFs and run the independent critical-subset baseline."""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

import PIL
import reportlab
from PIL import Image, ImageDraw, ImageFont
from reportlab.lib.pdfencrypt import StandardEncryption
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.cidfonts import UnicodeCIDFont
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas


ROOT = Path(__file__).resolve().parent
PDF_DIR = ROOT / "Fixtures"
FONT = Path(reportlab.__file__).resolve().parent / "fonts" / "Vera.ttf"
PASSWORD = "folio-synthetic"
# These are public test credentials for non-confidential, synthetic documents.
OWNER_PASSWORD = "folio-synthetic-owner"

FAMILIES = {
    "quote": (
        "single service",
        "quantity extension",
        "fractional price",
        "multiple units",
    ),
    "columns": ("one column", "two columns", "three columns", "four columns"),
    "table": ("four rows", "eight rows", "twelve rows", "sixteen rows"),
    "rotation": ("zero degrees", "90 degrees", "180 degrees", "270 degrees"),
    "crop": ("small inset", "offset origin", "wide inset", "asymmetric trim"),
    "font": (
        "Latin accents",
        "currency glyphs",
        "typographic ligature",
        "combining mark",
    ),
    "alpha": (
        "faint fill",
        "partly opaque fill",
        "overlapping fills",
        "opaque reference",
    ),
    "xobject": (
        "single placement",
        "reused placement",
        "nested placement",
        "reused nested placement",
    ),
    "raster": ("upright", "low resolution", "slight skew", "inverted"),
    "mixed": ("upright", "low resolution", "slight skew", "inverted"),
    "form": ("text field", "checked box", "radio group", "choice list"),
    "outline": ("two pages", "three pages", "four pages", "eight pages"),
    "annotation": ("note", "highlight", "internal link", "two notes"),
    "locked": (
        "read and print",
        "restricted print",
        "restricted edit",
        "restricted annotate",
    ),
    "cjk": ("Japanese", "simplified Chinese", "traditional Chinese", "Korean"),
    "paper": ("postcard", "A4 landscape", "square", "narrow receipt"),
}
CRITICAL_VARIANT = {
    "quote": 2,
    "columns": 2,
    "table": 4,
    "rotation": 2,
    "crop": 4,
    "font": 3,
    "alpha": 3,
    "xobject": 4,
    "raster": 3,
    "mixed": 1,
    "form": 1,
    "outline": 4,
    "annotation": 3,
    "locked": 1,
    "cjk": 1,
    "paper": 4,
}
SIZES = ((360, 240), (842, 595), (420, 420), (230, 620))
CJK = (
    ("HeiseiMin-W3", "日本語"),
    ("STSong-Light", "中文"),
    ("MSung-Light", "繁體中文"),
    ("HYSMyeongJo-Medium", "한국어"),
)


@dataclass(frozen=True)
class Case:
    family: str
    variant: int
    scenario: str

    @property
    def name(self) -> str:
        return f"{self.family}-{self.variant:02}"

    @property
    def critical(self) -> bool:
        return self.variant == CRITICAL_VARIANT[self.family]

    @property
    def pages(self) -> int:
        return (2, 3, 4, 8)[self.variant - 1] if self.family == "outline" else 1

    @property
    def size(self) -> tuple[int, int]:
        return SIZES[self.variant - 1] if self.family == "paper" else (612, 792)


def cases() -> list[Case]:
    return [
        Case(family, number, scenario)
        for family, variants in FAMILIES.items()
        for number, scenario in enumerate(variants, start=1)
    ]


def bitmap(number: int) -> Image.Image:
    background, ink = ("black", "white") if number == 4 else ("white", "black")
    sheet = Image.new("RGB", (540, 260), background)
    pen = ImageDraw.Draw(sheet)
    pen.text((28, 32), "WORK ORDER", fill=ink, font=ImageFont.truetype(str(FONT), 34))
    pen.text(
        (28, 125),
        "Client review 08 / 12",
        fill=ink,
        font=ImageFont.truetype(str(FONT), 23),
    )
    pen.line((28, 102, 490, 102), fill=ink, width=2)
    if number == 2:
        return sheet.resize((216, 104))
    if number == 3:
        return sheet.rotate(3, resample=Image.Resampling.BICUBIC, fillcolor=background)
    return sheet


def draw_form(canvas: Canvas, variant: int) -> None:
    form = canvas.acroForm
    position = {"x": 50, "y": 420}
    if variant == 1:
        form.textfield(name="contact", value="Trial Studio", **position)
    elif variant == 2:
        form.checkbox(name="accepted", checked=True, **position)
    elif variant == 3:
        form.radio(name="delivery", value="digital", selected=True, **position)
        form.radio(name="delivery", value="paper", x=50, y=380)
    else:
        form.choice(
            name="schedule", options=["Morning", "Evening"], value="Evening", **position
        )


def draw_article(canvas: Canvas, case: Case) -> None:
    family, variant = case.family, case.variant
    left, top = 48, case.size[1] - 140
    if family == "quote":
        units, cents = ((1, 10000), (3, 7500), (2, 1299), (12, 450))[variant - 1]
        canvas.drawString(left, top, f"Design review   Qty {units}")
        canvas.drawString(
            left, top - 28, f"Total AUD {units * cents // 100}.{units * cents % 100:02}"
        )
    elif family == "columns":
        for column in range(variant):
            x = left + column * 515 / variant
            for row, line in enumerate(
                ("Project record", "Delivery note", "Approval record")
            ):
                canvas.drawString(x, top - row * 23, f"{column + 1}. {line}")
    elif family == "table":
        for row in range(4 * variant):
            y = top - row * 24
            canvas.drawString(left, y, f"Item {row + 1:02d}")
            canvas.drawRightString(500, y, f"{(row + 1) * 25}.00")
            canvas.line(left, y - 7, 500, y - 7)
    elif family == "rotation":
        canvas.setPageRotation((variant - 1) * 90)
        canvas.drawString(left, 360, "Orientation anchor")
        canvas.line(left, 351, left + 145, 351)
    elif family == "crop":
        canvas.setCropBox(
            (
                (8, 8, 604, 784),
                (30, 8, 595, 785),
                (40, 36, 570, 750),
                (15, 45, 548, 775),
            )[variant - 1]
        )
        canvas.rect(20, 20, 572, 752)
    elif family == "font":
        canvas.setFont("TrialVera", 22)
        canvas.drawString(
            left, top, ("Résumé café", "€42.50", "ofﬁce ﬁt", "Cafe\u0301")[variant - 1]
        )
    elif family == "alpha":
        canvas.setFillColorRGB(0.02, 0.44, 0.38)
        canvas.setFillAlpha((0.15, 0.45, 0.65, 1.0)[variant - 1])
        canvas.rect(left, 330, 200, 120, fill=1, stroke=0)
        if variant == 3:
            canvas.setFillColorRGB(0.9, 0.4, 0.15)
            canvas.circle(230, 420, 78, fill=1, stroke=0)
    elif family == "xobject":
        canvas.beginForm("mark", 0, 0, 40, 40)
        canvas.circle(20, 20, 18, fill=1)
        canvas.endForm()
        name = "mark"
        if variant > 2:
            canvas.beginForm("frame", 0, 0, 44, 44)
            canvas.rect(0, 0, 44, 44)
            canvas.doForm(name)
            canvas.endForm()
            name = "frame"
        canvas.translate(left, 450)
        canvas.doForm(name)
        if variant % 2 == 0:
            canvas.translate(90, 0)
            canvas.doForm(name)
    elif family in {"mixed", "raster"}:
        canvas.drawImage(ImageReader(bitmap(variant)), left, 345, width=450, height=216)
    elif family == "form":
        draw_form(canvas, variant)
    elif family == "annotation":
        if variant in (1, 4):
            canvas.textAnnotation(
                "Synthetic review note", Rect=(left, 425, left + 25, 450)
            )
            if variant == 4:
                canvas.textAnnotation(
                    "Second review note", Rect=(left + 120, 425, left + 145, 450)
                )
        elif variant == 2:
            canvas.drawString(left, 420, "Review this paragraph")
            canvas.highlightAnnotation("Review", (left, 418, left + 116, 432))
        else:
            canvas.bookmarkPage("start")
            canvas.drawString(left, 420, "Return to page start")
            canvas.linkRect("Page start", "start", (left, 418, left + 116, 434))
    elif family == "cjk":
        font, phrase = CJK[variant - 1]
        canvas.setFont(font, 24)
        canvas.drawString(left, top, phrase)
    elif family == "paper":
        canvas.rect(15, 15, case.size[0] - 30, case.size[1] - 30)
    elif family == "locked":
        canvas.drawString(left, top, "Synthetic restricted document")


def generate(case: Case) -> bytes:
    encryption = None
    if case.family == "locked":
        encryption = StandardEncryption(
            PASSWORD,
            OWNER_PASSWORD,
            strength=128,
            canPrint=case.variant != 2,
            canModify=case.variant != 3,
            canAnnotate=case.variant != 4,
        )
    stream = io.BytesIO()
    canvas = Canvas(
        stream, pagesize=case.size, invariant=1, pageCompression=1, encrypt=encryption
    )
    canvas.setTitle(f"Folio trial / {case.name}")
    canvas.setAuthor("Folio synthetic trial corpus")
    for page in range(1, case.pages + 1):
        if case.family != "raster":
            canvas.setFont("Helvetica-Bold", 16)
            canvas.drawString(48, min(case.size[1] - 48, 540), case.name)
            canvas.setFont("Helvetica", 11)
            canvas.drawString(48, min(case.size[1] - 74, 516), case.scenario)
        if case.family == "outline":
            canvas.bookmarkPage(f"page{page}")
            canvas.addOutlineEntry(f"Section {page}", f"page{page}")
            canvas.drawString(48, 410, f"Section {page}")
        else:
            draw_article(canvas, case)
        canvas.showPage()
    canvas.save()
    return stream.getvalue()


def write_new_or_identical(path: Path, data: bytes) -> None:
    # Publish only complete artifacts. Hard-link creation fails if another writer won.
    with tempfile.NamedTemporaryFile(dir=path.parent) as staging:
        staging.write(data)
        staging.flush()
        try:
            os.link(staging.name, path)
        except FileExistsError:
            if path.is_symlink() or not path.is_file() or path.read_bytes() != data:
                raise ValueError(
                    f"{path.name} exists with different content; compare before replacing"
                )


def build() -> None:
    pdfmetrics.registerFont(TTFont("TrialVera", str(FONT)))
    for name, _ in CJK:
        pdfmetrics.registerFont(UnicodeCIDFont(name))
    PDF_DIR.mkdir(exist_ok=True)
    if PDF_DIR.is_symlink():
        raise ValueError("Fixtures must be a local directory")
    catalog = io.StringIO(newline="")
    writer = csv.writer(catalog, lineterminator="\n")
    writer.writerow(("fixture", "family", "scenario", "pages", "subset", "sha256"))
    for case in cases():
        data = generate(case)
        write_new_or_identical(PDF_DIR / f"{case.name}.pdf", data)
        subset = "critical" if case.critical else "reserve"
        writer.writerow(
            (case.name, case.family, case.scenario, case.pages, subset, digest(data))
        )
    write_new_or_identical(ROOT / "catalog.csv", catalog.getvalue().encode())


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def run(*command: str, check: bool = True) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(command, capture_output=True, timeout=30, check=check)


def verify(case: Case, expected_digest: str) -> dict[str, object]:
    path = PDF_DIR / f"{case.name}.pdf"
    input_digest = digest(path.read_bytes())
    if input_digest != expected_digest:
        raise ValueError("fixture digest differs from catalog")
    password: list[str] = []
    if case.family == "locked":
        probe = run("pdfinfo", str(path), check=False)
        if probe.returncode == 0 or b"password" not in probe.stderr.lower():
            raise ValueError(
                "reading locked fixture without password did not report a password error"
            )
        password = ["-upw", PASSWORD]
    metadata = run("pdfinfo", "-box", *password, str(path)).stdout.decode()
    count = re.search(r"^Pages:\s+(\d+)$", metadata, re.MULTILINE)
    if count is None or int(count[1]) != case.pages:
        raise ValueError("unexpected page count")
    extracted = run("pdftotext", *password, str(path), "-").stdout.decode().strip()
    if case.family == "raster":
        if extracted:
            raise ValueError("raster fixture contains unexpected extractable text")
    elif case.name not in extracted:
        raise ValueError("fixture ID missing from extracted page text")
    expected = {
        "quote": "Total AUD 225.00",
        "form": "Trial Studio",
        "font": "ofﬁce ﬁt",
        "outline": f"Section {case.pages}",
        "table": "400.00",
        "cjk": "日本語",
        "rotation": "Orientation anchor",
        "annotation": "Return to page start",
    }
    if case.family in expected and expected[case.family] not in extracted:
        raise ValueError("expected semantic text missing")
    expected_property = {
        "rotation": r"^Page rot:\s+90$",
        "form": r"^Form:\s+AcroForm$",
        "locked": r"^Encrypted:\s+yes\b",
        "paper": r"^Page size:\s+230 x 620 pts",
        "crop": r"^CropBox:\s+15\.00\s+45\.00\s+548\.00\s+775\.00$",
    }.get(case.family)
    if expected_property and not re.search(expected_property, metadata, re.MULTILINE):
        raise ValueError("expected PDF feature missing from metadata")
    if case.family in ("raster", "mixed"):
        images = run("pdfimages", "-list", str(path)).stdout.decode()
        if not re.search(r"^\s*1\s+0\s+image\s+540\s+260\b", images, re.MULTILINE):
            raise ValueError("expected embedded raster missing")
    if case.family == "font":
        fonts = run("pdffonts", str(path)).stdout.decode()
        if not re.search(r"VeraSans.*yes\s+yes\s+yes", fonts):
            raise ValueError("expected embedded subset with Unicode mapping missing")
    # PDF syntax acceptance alone is insufficient. Exercise actual rasterization for every page.
    rasters = []
    for page in range(1, case.pages + 1):
        result = run(
            "pdftoppm",
            *password,
            "-f",
            str(page),
            "-l",
            str(page),
            "-singlefile",
            "-scale-to",
            "360",
            "-png",
            str(path),
        )
        image = Image.open(io.BytesIO(result.stdout)).convert("L")
        histogram = image.histogram()
        if sum(histogram[:235]) < 15 or sum(histogram[245:]) < 15:
            raise ValueError(f"page {page} render lacks visible foreground or paper")
        rasters.append(digest(result.stdout))
    return {
        "fixture": case.name,
        "status": "pass",
        "input_sha256": input_digest,
        "pages": case.pages,
        "text_sha256": digest(extracted.encode()),
        "png_sha256": rasters,
    }


def check(output: Path) -> bool:
    with (ROOT / "catalog.csv").open(newline="") as source:
        hashes = {row["fixture"]: row["sha256"] for row in csv.DictReader(source)}
    records = []
    for case in cases():
        if case.critical:
            try:
                records.append(verify(case, hashes[case.name]))
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
                records.append(
                    {"fixture": case.name, "status": "fail", "error": str(exc)}
                )
    version = run("pdfinfo", "-v").stderr.decode().splitlines()[0]
    evidence = {
        "scope": "Independent Poppler fixture baseline",
        "vendor_trials": "not run",
        "system": platform.system(),
        "os": platform.mac_ver()[0],
        "architecture": platform.machine(),
        "python": platform.python_version(),
        "reportlab": reportlab.Version,
        "pillow": PIL.__version__,
        "poppler": version,
        "results": records,
        "generator_sha256": digest(Path(__file__).read_bytes()),
        "not_exercised": [case.name for case in cases() if not case.critical],
    }
    data = (json.dumps(evidence, ensure_ascii=False, indent=2) + "\n").encode()
    write_new_or_identical(output, data)
    return all(record["status"] == "pass" for record in records)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "check"))
    parser.add_argument(
        "--output", type=Path, help="new evidence JSON path for the check action"
    )
    args = parser.parse_args()
    try:
        if args.action == "build":
            if args.output is not None:
                parser.error("--output applies only to check")
            build()
            print(
                f"Generated or verified byte identity of {len(cases())} synthetic fixtures."
            )
        else:
            if args.output is None:
                parser.error(
                    "supply --output FILE to retain the observed baseline result"
                )
            if not check(args.output):
                print(
                    f"One or more baseline checks failed. See {args.output}.",
                    file=sys.stderr,
                )
                return 1
            print(
                f"Passed all {len(CRITICAL_VARIANT)} independent fixture baseline checks."
            )
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f"Trial corpus error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
