import sys, pathlib, re, pymupdf4llm
src = pathlib.Path(sys.argv[1]); out = src / "processed"; out.mkdir(exist_ok=True)
used = set()
for pdf in sorted(src.glob("*.pdf")):
    name = re.sub(r"\s+", " ", pdf.stem).strip()
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    md = pymupdf4llm.to_markdown(str(pdf))
    dest = out / f"{slug}.md"
    if slug in used: dest = out / f"{slug}-v2.md"
    used.add(slug)
    dest.write_text(f"---\ntitle: \"{name}\"\nsource: \"../{pdf.name}\"\n---\n\n{md}")
    print(dest.name, len(md))
