#!/usr/bin/env python3
"""Add the four audio files to project.pbxproj.

The project lists every source explicitly -- no synchronized groups -- so a new
file needs four entries: a PBXBuildFile, a PBXFileReference, a place in its
group's children, and a line in its target's Sources phase. The view also needs
a new PBXGroup, because CFAL3/Views/Audio does not exist in the project yet.

Anchored on ProgressSync's own four entries, which are the same shape.
"""
import re, shutil, sys

PATH = "CFAL3.xcodeproj/project.pbxproj"
src = open(PATH).read()
before = src

APP = [
    ("AUDIOLIB0000000000000001", "AUDIOLIB0000000000000002", "AudioLibrary.swift", "services"),
    ("AUDIOPLY0000000000000001", "AUDIOPLY0000000000000002", "AudioPlayer.swift", "services"),
    ("AUDIOVIEW000000000000001", "AUDIOVIEW000000000000002", "AudioLibraryView.swift", "view"),
]
TEST = ("AUDIOTEST000000000000001", "AUDIOTEST000000000000002", "AudioLibraryTests.swift")
GROUP_ID = "AUDIOGRP0000000000000001"

for ref, build, name, _ in APP + [TEST + ("test",)]:
    assert len(ref) == 24 and len(build) == 24, (ref, build)
assert len(GROUP_ID) == 24


def once(text, anchor, addition, label):
    """Insert `addition` immediately after the single occurrence of `anchor`."""
    if text.count(anchor) != 1:
        sys.exit(f"ABORT: anchor for {label} appears {text.count(anchor)} times")
    return text.replace(anchor, anchor + addition, 1)


# 1. PBXBuildFile
anchor = "\t\t10B4C4B40000000000000012 /* ProgressSync.swift in Sources */ = {isa = PBXBuildFile; fileRef = 10B4C4B40000000000000011 /* ProgressSync.swift */; };\n"
add = "".join(
    f"\t\t{b} /* {n} in Sources */ = {{isa = PBXBuildFile; fileRef = {r} /* {n} */; }};\n"
    for r, b, n, _ in APP
)
src = once(src, anchor, add, "app PBXBuildFile")

anchor = "\t\tDD02PSYN0001000100010001 /* ProgressSyncTests.swift in Sources */ = {isa = PBXBuildFile; fileRef = DD02PSYN0002000200020002 /* ProgressSyncTests.swift */; };\n"
r, b, n = TEST
src = once(src, anchor,
           f"\t\t{b} /* {n} in Sources */ = {{isa = PBXBuildFile; fileRef = {r} /* {n} */; }};\n",
           "test PBXBuildFile")

# 2. PBXFileReference
anchor = "\t\t10B4C4B40000000000000011 /* ProgressSync.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ProgressSync.swift; sourceTree = \"<group>\"; };\n"
add = "".join(
    f"\t\t{r} /* {n} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {n}; sourceTree = \"<group>\"; }};\n"
    for r, b, n, _ in APP
)
src = once(src, anchor, add, "app PBXFileReference")

anchor = "\t\tDD02PSYN0002000200020002 /* ProgressSyncTests.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ProgressSyncTests.swift; sourceTree = \"<group>\"; };\n"
src = once(src, anchor,
           f"\t\t{r} /* {n} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {n}; sourceTree = \"<group>\"; }};\n",
           "test PBXFileReference")

# 3a. Services group children -- the two service files
anchor = "\t\t\t\t10B4C4B40000000000000011 /* ProgressSync.swift */,\n"
add = "".join(
    f"\t\t\t\t{r} /* {n} */,\n" for r, b, n, kind in APP if kind == "services"
)
src = once(src, anchor, add, "Services group children")

# 3b. A new PBXGroup for Views/Audio, placed before the Cards group object
anchor = "\t\t16C1FB312A6344FF853A503D /* Cards */ = {\n"
group = (
    f"\t\t{GROUP_ID} /* Audio */ = {{\n"
    "\t\t\tisa = PBXGroup;\n"
    "\t\t\tchildren = (\n"
    f"\t\t\t\tAUDIOVIEW000000000000001 /* AudioLibraryView.swift */,\n"
    "\t\t\t);\n"
    "\t\t\tpath = Audio;\n"
    "\t\t\tsourceTree = \"<group>\";\n"
    "\t\t};\n"
)
if src.count(anchor) != 1:
    sys.exit("ABORT: Cards group object anchor not unique")
src = src.replace(anchor, group + anchor, 1)

# 3c. Hang the Audio group off Views, before Cards so it reads alphabetically
anchor = "\t\t\t\t16C1FB312A6344FF853A503D /* Cards */,\n"
src = once(src, "\t\t\t\tD035C338D3A74118829E51F1 /* Browse */,\n",
           f"\t\t\t\t{GROUP_ID} /* Audio */,\n", "Views group children")

# 3d. Test group children
anchor = "\t\t\t\tDD02PSYN0002000200020002 /* ProgressSyncTests.swift */,\n"
src = once(src, anchor, f"\t\t\t\t{r} /* {n} */,\n", "test group children")

# 4. Sources build phases
anchor = "\t\t\t\t10B4C4B40000000000000012 /* ProgressSync.swift in Sources */,\n"
add = "".join(f"\t\t\t\t{b} /* {nm} in Sources */,\n" for _, b, nm, _ in APP)
src = once(src, anchor, add, "app Sources phase")

anchor = "\t\t\t\tDD02PSYN0001000100010001 /* ProgressSyncTests.swift in Sources */,\n"
src = once(src, anchor, f"\t\t\t\t{b} /* {n} in Sources */,\n", "test Sources phase")

# Checks
def count(text, needle):
    return text.count(needle)

for _, _, nm, _ in APP + [TEST + ("test",)]:
    for needle, label in [
        (f"/* {nm} */ = {{isa = PBXFileReference", "fileRef"),
        (f"/* {nm} in Sources */ = {{isa = PBXBuildFile", "buildFile"),
    ]:
        if count(src, needle) != 1:
            sys.exit(f"ABORT: {nm} {label} appears {count(src, needle)} times")

print(f"'in Sources' lines: {count(before, 'in Sources */,')} -> {count(src, 'in Sources */,')}")
print(f"PBXFileReference:   {count(before, 'isa = PBXFileReference')} -> {count(src, 'isa = PBXFileReference')}")
print(f"PBXGroup:           {count(before, 'isa = PBXGroup')} -> {count(src, 'isa = PBXGroup')}")
if src.count("{") != src.count("}"):
    sys.exit(f"ABORT: unbalanced braces {src.count('{')} vs {src.count('}')}")

shutil.copy(PATH, PATH + ".bak")
open(PATH, "w").write(src)
print(f"\nwrote {PATH} (backup at {PATH}.bak)")
