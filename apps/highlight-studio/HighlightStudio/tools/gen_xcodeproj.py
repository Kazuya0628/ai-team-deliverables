#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""HighlightStudio.xcodeproj の project.pbxproj を Sources/ の一覧から生成する。

仕様:
- Sources/ 配下の .swift を再帰列挙し、ディレクトリ構造を PBXGroup ツリーへ
  ミラーリングする（Sources/ が空でもクラッシュせず空グループを出す）。
- UUID は決定論的: md5(種別 + プロジェクトルート相対パス).hexdigest()[:24].upper()
  種別接頭辞: G=グループ / F=ファイル参照 / B=ビルドファイル / P=ビルドフェーズ /
             T=ネイティブターゲット / J=PBXProject / C=ビルド設定 / L=設定リスト
  → 再実行してもバイト単位で同一の出力になる。
- 出力は OpenStep 旧形式 plist（objectVersion 56、archiveVersion 1）。
- 書き出し後に自己検証を行い、失敗なら非ゼロで終了する。
- project.xcworkspace/contents.xcworkspacedata も生成する。

python3 標準ライブラリのみを使用（macOS / Linux 両方で動作）。
"""

import hashlib
import os
import re
import subprocess
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES_DIR = os.path.join(PROJECT_ROOT, "Sources")
XCODEPROJ_DIR = os.path.join(PROJECT_ROOT, "HighlightStudio.xcodeproj")
PBXPROJ_PATH = os.path.join(XCODEPROJ_DIR, "project.pbxproj")
WORKSPACE_PATH = os.path.join(XCODEPROJ_DIR, "project.xcworkspace", "contents.xcworkspacedata")

APP_NAME = "HighlightStudio"
BUNDLE_ID = "com.aiteam.highlightstudio"
DEPLOYMENT_TARGET = "14.0"
SWIFT_VERSION = "5.0"
OBJECT_VERSION = 56
LAST_UPGRADE_CHECK = 1500
CREATED_ON_TOOLS_VERSION = "15.0"

WORKSPACE_XML = (
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<Workspace version="1.0"><FileRef location="self:"/></Workspace>\n'
)

SECTION_ORDER = [
    "PBXBuildFile",
    "PBXFileReference",
    "PBXGroup",
    "PBXNativeTarget",
    "PBXProject",
    "PBXSourcesBuildPhase",
    "PBXFrameworksBuildPhase",
    "PBXResourcesBuildPhase",
    "XCBuildConfiguration",
    "XCConfigurationList",
]


# --------------------------------------------------------------------------
# 決定論的 UUID
# --------------------------------------------------------------------------

def uid(kind, key):
    """md5(種別 + パス)[:24] を大文字 hex で返す。種別が違えば同じパスでも衝突しない。"""
    return hashlib.md5((kind + key).encode("utf-8")).hexdigest()[:24].upper()


U_MAIN_GROUP = uid("G", "")                       # プロジェクト直下グループ
U_PRODUCTS_GROUP = uid("G", "Products")
U_PHASE_SOURCES = uid("P", "Sources")
U_PHASE_FRAMEWORKS = uid("P", "Frameworks")
U_PHASE_RESOURCES = uid("P", "Resources")
U_TARGET = uid("T", APP_NAME)
U_PROJECT = uid("J", "project")
U_CONFIG_DEBUG = uid("C", "Debug")
U_CONFIG_RELEASE = uid("C", "Release")
U_CONFLIST_TARGET = uid("L", "target:" + APP_NAME)
U_CONFLIST_PROJECT = uid("L", "project:" + APP_NAME)


# --------------------------------------------------------------------------
# Sources/ 走査
# --------------------------------------------------------------------------

def collect_swift_files():
    """Sources/ 配下の .swift をプロジェクトルート相対 POSIX パスで再帰列挙（ソート済み）。"""
    files = []
    if os.path.isdir(SOURCES_DIR):
        for dirpath, dirnames, filenames in os.walk(SOURCES_DIR):
            dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
            for fn in sorted(filenames):
                if fn.endswith(".swift"):
                    rel = os.path.relpath(os.path.join(dirpath, fn), PROJECT_ROOT)
                    files.append(rel.replace(os.sep, "/"))
    files.sort()
    return files


def build_model(swift_files):
    """グループ / ファイル参照 / ビルドファイルのモデルを組み立てる。

    groups:      uid -> {"name", "path"(None 可), "dirs"[rel], "files"[uid]}
    file_refs:   uid -> {"name", "path", "rel"}
    build_files: uid -> (file_ref uid, rel)
    """
    groups = {}
    file_refs = {}
    build_files = {}

    def ensure_group(rel):
        g = uid("G", rel)
        if g not in groups:
            # Sources グループは path=Sources、サブグループは親からの相対で basename
            path = "Sources" if rel == "Sources" else os.path.basename(rel)
            groups[g] = {"name": os.path.basename(rel), "path": path, "dirs": [], "files": []}
        return g

    # .swift を（直接・間接に）含む Sources/ 配下の全ディレクトリ
    dirs = set()
    for rel in swift_files:
        d = os.path.dirname(rel)
        while d.startswith("Sources/"):
            dirs.add(d)
            parent = os.path.dirname(d)
            if not parent:
                break
            d = parent

    for d in sorted(dirs):
        ensure_group(d)
    sources_group = ensure_group("Sources")

    for d in sorted(dirs):
        parent = os.path.dirname(d)
        pg = ensure_group(parent if parent else "Sources")
        if d not in groups[pg]["dirs"]:
            groups[pg]["dirs"].append(d)

    for rel in swift_files:
        parent = os.path.dirname(rel)
        pg = ensure_group(parent if parent else "Sources")
        f = uid("F", rel)
        file_refs[f] = {"name": os.path.basename(rel), "path": os.path.basename(rel), "rel": rel}
        b = uid("B", rel)
        build_files[b] = (f, rel)
        groups[pg]["files"].append(f)

    # 子の並び順を決定論化（ディレクトリ名順 → ファイル名順）
    for g in groups.values():
        g["dirs"].sort(key=lambda rel: os.path.basename(rel))
        g["files"].sort(key=lambda fu: file_refs[fu]["name"])

    # Products の .app ファイル参照
    app_rel = "Products/" + APP_NAME + ".app"
    app_ref = uid("F", app_rel)
    file_refs[app_ref] = {"name": APP_NAME + ".app", "path": APP_NAME + ".app", "rel": app_rel}

    return groups, file_refs, build_files, sources_group, app_ref


# --------------------------------------------------------------------------
# pbxproj 生成（OpenStep 旧形式 plist）
# --------------------------------------------------------------------------

_UNQUOTED_RE = re.compile(r"^[A-Za-z0-9_./]+$")


def q(value):
    """OpenStep plist の文字列リテラル。識別子として安全なものは素のまま出す。"""
    if value == "":
        return '""'
    if _UNQUOTED_RE.match(value):
        return value
    return '"%s"' % value.replace("\\", "\\\\").replace('"', '\\"')


def list_prop(key, item_lines, indent=3):
    """key = ( ... ); 形式のリストプロパティ（空でも改行形式を維持）。"""
    pad = "\t" * indent
    lines = ["%s%s = (" % (pad, key)]
    lines.extend(item_lines)
    lines.append("%s);" % pad)
    return lines


def entry(uid_, comment, isa, body_lines):
    lines = ["\t\t%s /* %s */ = {" % (uid_, comment)]
    lines.append("\t\t\tisa = %s;" % isa)
    lines.extend(body_lines)
    lines.append("\t\t};")
    return lines


def ref_line(u, label, indent=4):
    return "%s%s /* %s */," % ("\t" * indent, u, label)


def generate(groups, file_refs, build_files, sources_group, app_ref):
    sections = {name: [] for name in SECTION_ORDER}

    # --- PBXBuildFile -----------------------------------------------------
    s = sections["PBXBuildFile"]
    for b, (f, rel) in sorted(build_files.items(), key=lambda kv: kv[1][1]):
        s.extend(entry(b, "%s in Sources" % file_refs[f]["name"], "PBXBuildFile",
                       ["\t\t\tfileRef = %s /* %s */;" % (f, file_refs[f]["name"])]))

    # --- PBXFileReference -------------------------------------------------
    s = sections["PBXFileReference"]
    for f, meta in sorted(file_refs.items(), key=lambda kv: kv[1]["rel"]):
        if meta["rel"] == "Products/" + APP_NAME + ".app":
            body = [
                "\t\t\texplicitFileType = wrapper.application;",
                "\t\t\tincludeInIndex = 0;",
                "\t\t\tpath = %s;" % q(meta["path"]),
                "\t\t\tsourceTree = BUILT_PRODUCTS_DIR;",
            ]
        else:
            body = [
                "\t\t\texplicitFileType = sourcecode.swift;",
                "\t\t\tfileEncoding = 4;",
                "\t\t\tpath = %s;" % q(meta["path"]),
                '\t\t\tsourceTree = "<group>";',
            ]
        s.extend(entry(f, meta["name"], "PBXFileReference", body))

    # --- PBXGroup ---------------------------------------------------------
    s = sections["PBXGroup"]

    # mainGroup（プロジェクト直下: children = [Sources, Products]、path なし）
    main_children = [ref_line(sources_group, "Sources"), ref_line(uid("G", "Products"), "Products")]
    body = list_prop("children", main_children)
    body.append('\t\t\tsourceTree = "<group>";')
    s.extend(entry(U_MAIN_GROUP, APP_NAME, "PBXGroup", body))

    # Products グループ（path なし、.app 参照のみ）
    body = list_prop("children", [ref_line(app_ref, APP_NAME + ".app")])
    body.append('\t\t\tsourceTree = "<group>";')
    s.extend(entry(U_PRODUCTS_GROUP, "Products", "PBXGroup", body))

    # Sources ツリー（rel 順で決定論的に。空でも空 children のグループを出す）
    group_rels = sorted(groups.items(), key=_group_sort_key)
    for g, meta in group_rels:
        item_uids = [uid("G", d) for d in meta["dirs"]] + meta["files"]
        labels = {uid("G", d): os.path.basename(d) for d in meta["dirs"]}
        for fu in meta["files"]:
            labels[fu] = file_refs[fu]["name"]
        body = list_prop("children", [ref_line(cu, labels[cu]) for cu in item_uids])
        body.append("\t\t\tpath = %s;" % q(meta["path"]))
        body.append('\t\t\tsourceTree = "<group>";')
        s.extend(entry(g, meta["name"], "PBXGroup", body))

    # --- PBXNativeTarget --------------------------------------------------
    phases = [
        (U_PHASE_SOURCES, "Sources"),
        (U_PHASE_FRAMEWORKS, "Frameworks"),
        (U_PHASE_RESOURCES, "Resources"),
    ]
    body = ["\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXNativeTarget \"%s\" */;"
            % (U_CONFLIST_TARGET, APP_NAME)]
    body.extend(list_prop("buildPhases", [ref_line(pu, label) for pu, label in phases]))
    body.extend(list_prop("buildRules", []))
    body.extend(list_prop("dependencies", []))
    body.append("\t\t\tname = %s;" % APP_NAME)
    body.append("\t\t\tproductName = %s;" % APP_NAME)
    body.append("\t\t\tproductReference = %s /* %s.app */;" % (app_ref, APP_NAME))
    body.append("\t\t\tproductType = \"com.apple.product-type.application\";")
    sections["PBXNativeTarget"].extend(entry(U_TARGET, APP_NAME, "PBXNativeTarget", body))

    # --- PBXProject -------------------------------------------------------
    body = [
        "\t\t\tattributes = {",
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;",
        "\t\t\t\tLastSwiftUpdateCheck = %d;" % LAST_UPGRADE_CHECK,
        "\t\t\t\tLastUpgradeCheck = %d;" % LAST_UPGRADE_CHECK,
        "\t\t\t\tTargetAttributes = {",
        "\t\t\t\t\t%s = {" % U_TARGET,
        "\t\t\t\t\t\tCreatedOnToolsVersion = %s;" % q(CREATED_ON_TOOLS_VERSION),
        "\t\t\t\t\t\tLastSwiftMigration = %d;" % LAST_UPGRADE_CHECK,
        "\t\t\t\t\t};",
        "\t\t\t\t};",
        "\t\t\t};",
        "\t\t\tbuildConfigurationList = %s /* Build configuration list for PBXProject \"%s\" */;"
        % (U_CONFLIST_PROJECT, APP_NAME),
        "\t\t\tcompatibilityVersion = \"Xcode 14.0\";",
        "\t\t\tdevelopmentRegion = en;",
        "\t\t\thasScannedForEncodings = 0;",
    ]
    body.extend(list_prop("knownRegions", ["\t\t\t\ten,", "\t\t\t\tBase,"]))
    body.append("\t\t\tmainGroup = %s;" % U_MAIN_GROUP)
    body.append("\t\t\tproductRefGroup = %s;" % U_PRODUCTS_GROUP)
    body.append("\t\t\tprojectDirPath = \"\";")
    body.append("\t\t\tprojectRoot = \"\";")
    body.extend(list_prop("targets", [ref_line(U_TARGET, APP_NAME)]))
    sections["PBXProject"].extend(entry(U_PROJECT, "Project object", "PBXProject", body))

    # --- PBXSourcesBuildPhase ---------------------------------------------
    bf_items = sorted(build_files.items(), key=lambda kv: kv[1][1])
    files_lines = [ref_line(b, "%s in Sources" % file_refs[f]["name"]) for b, (f, _rel) in bf_items]
    body = ["\t\t\tbuildActionMask = 2147483647;"]
    body.extend(list_prop("files", files_lines))
    body.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    sections["PBXSourcesBuildPhase"].extend(entry(U_PHASE_SOURCES, "Sources", "PBXSourcesBuildPhase", body))

    # --- PBXFrameworksBuildPhase / PBXResourcesBuildPhase（空でよい）-------
    for pu, label in ((U_PHASE_FRAMEWORKS, "Frameworks"), (U_PHASE_RESOURCES, "Resources")):
        body = ["\t\t\tbuildActionMask = 2147483647;"]
        body.extend(list_prop("files", []))
        body.append("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
        sections["PBX" + label + "BuildPhase"].extend(
            entry(pu, label, "PBX" + label + "BuildPhase", body))

    # --- XCBuildConfiguration ---------------------------------------------
    def settings_for(name, is_debug):
        st = {
            "ARCHS": "arm64",
            "CODE_SIGN_IDENTITY": "-",
            "CODE_SIGN_STYLE": "Manual",
            "DEVELOPMENT_TEAM": "",
            "ENABLE_PREVIEWS": "YES",
            "ENABLE_TESTABILITY": "YES" if is_debug else "NO",
            "GCC_OPTIMIZATION_LEVEL": "none" if is_debug else "s",
            "GENERATE_INFOPLIST_FILE": "YES",
            "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.video",
            "MACOSX_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
            "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "SDKROOT": "macosx",
            "SWIFT_EMIT_LOC_STRINGS": "NO",
            "SWIFT_VERSION": SWIFT_VERSION,
        }
        if is_debug:
            st["ONLY_ACTIVE_ARCH"] = "YES"
            st["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            st["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
        else:
            st["SWIFT_OPTIMIZATION_LEVEL"] = "-O"
        return st

    for cu, name, is_debug in ((U_CONFIG_DEBUG, "Debug", True), (U_CONFIG_RELEASE, "Release", False)):
        body = ["\t\t\tbuildSettings = {"]
        for key in sorted(settings_for(name, is_debug)):
            body.append("\t\t\t\t%s = %s;" % (key, q(settings_for(name, is_debug)[key])))
        body.append("\t\t\t};")
        body.append("\t\t\tname = %s;" % name)
        sections["XCBuildConfiguration"].extend(entry(cu, name, "XCBuildConfiguration", body))

    # --- XCConfigurationList ----------------------------------------------
    def conflist_body():
        body = list_prop("buildConfigurations",
                         [ref_line(U_CONFIG_DEBUG, "Debug"), ref_line(U_CONFIG_RELEASE, "Release")])
        body.append("\t\t\tdefaultConfigurationIsVisible = 0;")
        body.append("\t\t\tdefaultConfigurationName = Release;")
        return body

    sections["XCConfigurationList"].extend(
        entry(U_CONFLIST_TARGET, 'Build configuration list for PBXNativeTarget "%s"' % APP_NAME,
              "XCConfigurationList", conflist_body()))
    sections["XCConfigurationList"].extend(
        entry(U_CONFLIST_PROJECT, 'Build configuration list for PBXProject "%s"' % APP_NAME,
              "XCConfigurationList", conflist_body()))

    # --- ファイル全体を組み立て -------------------------------------------
    parts = [
        "// !$*UTF8*$!",
        "{",
        "\tarchiveVersion = 1;",
        "\tclasses = {",
        "\t};",
        "\tobjectVersion = %d;" % OBJECT_VERSION,
        "\tobjects = {",
    ]
    for name in SECTION_ORDER:
        parts.append("/* Begin %s section */" % name)
        parts.extend(sections[name])
        parts.append("/* End %s section */" % name)
    parts.append("\t};")
    parts.append("\trootObject = %s /* Project object */;" % U_PROJECT)
    parts.append("}")
    return "\n".join(parts) + "\n"


def _group_sort_key(item):
    _g, meta = item
    return (meta["name"], meta["path"])


# --------------------------------------------------------------------------
# 自己検証
# --------------------------------------------------------------------------

_HEADER_RE = re.compile(r"(?m)^\t\t([0-9A-F]{24}) /\* .*? \*/ = \{\n\t\t\tisa = (\w+);")


def verify(text):
    """(a) 波括弧バランス (b) 未定義 UUID 参照ゼロ (c) セクション一覧、を検証する。"""
    errors = []
    info = []

    # (c) セクション名一覧を `python3 -c` の簡易トークナイズで取得
    snippet = (
        "import re,sys\n"
        "t=open(sys.argv[1],encoding='utf-8').read()\n"
        "print('\\n'.join(re.findall(r'^/\\* Begin (.+?) section \\*/$',t,re.M)))"
    )
    try:
        proc = subprocess.run([sys.executable, "-I", "-c", snippet, PBXPROJ_PATH],
                              capture_output=True, text=True, timeout=30)
        if proc.returncode != 0:
            errors.append("section-tokenize subprocess failed: %s" % proc.stderr.strip())
        else:
            names = [n for n in proc.stdout.split("\n") if n]
            info.append("sections: %s" % ", ".join(names))
            if names != SECTION_ORDER:
                errors.append("section order mismatch: %s" % names)
    except Exception as exc:  # noqa: BLE001
        errors.append("section-tokenize subprocess raised: %r" % exc)

    # (a) 波括弧バランス（全体 + セクションごと）
    if text.count("{") != text.count("}"):
        errors.append("brace imbalance overall: {=%d }=%d" % (text.count("{"), text.count("}")))
    begin_iter = list(re.finditer(r"(?m)^/\* Begin (\w+) section \*/$", text))
    for i, m in enumerate(begin_iter):
        end_re = re.compile(r"(?m)^/\* End %s section \*/$" % re.escape(m.group(1)))
        end_m = end_re.search(text, m.end())
        if end_m is None:
            errors.append("missing End marker for %s" % m.group(1))
            continue
        chunk = text[m.end():end_m.start()]
        if chunk.count("{") != chunk.count("}"):
            errors.append("brace imbalance in %s: {=%d }=%d"
                          % (m.group(1), chunk.count("{"), chunk.count("}")))

    # (b) 全 24 桁 hex UUID が定義済みオブジェクトであること（未定義参照ゼロ）
    isa_map = dict((m.group(1), m.group(2)) for m in _HEADER_RE.finditer(text))
    if not isa_map:
        errors.append("no object definitions parsed")
    all_tokens = set(re.findall(r"(?<![0-9A-Fa-f])[0-9A-F]{24}(?![0-9A-Fa-f])", text))
    stray = sorted(all_tokens - set(isa_map))
    if stray:
        errors.append("undefined UUID references (%d): %s" % (len(stray), ", ".join(stray)))

    # 参照先の isa が文脈に合うこと（children→Group/FileRef、files→BuildFile、等）
    objects_end = text.find("\n\t};\n\trootObject")
    headers = list(_HEADER_RE.finditer(text))
    contexts = []  # (参照 uid, 許容 isa 集合)
    LIST_FIELDS = {
        "children": {"PBXGroup", "PBXFileReference"},
        "files": {"PBXBuildFile"},
        "buildPhases": {"PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase"},
        "buildConfigurations": {"XCBuildConfiguration"},
        "targets": {"PBXNativeTarget"},
    }
    SCALAR_FIELDS = {
        "fileRef": {"PBXFileReference"},
        "mainGroup": {"PBXGroup"},
        "productRefGroup": {"PBXGroup"},
        "productReference": {"PBXFileReference"},
        "buildConfigurationList": {"XCConfigurationList"},
    }
    for i, m in enumerate(headers):
        start = m.end()
        stop = headers[i + 1].start() if i + 1 < len(headers) else (objects_end if objects_end >= 0 else len(text))
        body = text[start:stop]
        for field, allowed in LIST_FIELDS.items():
            lm = re.search(r"\n\t\t\t%s = \(\n(.*?)\n\t\t\t\);" % field, body, re.S)
            if lm:
                contexts.extend((tok, allowed) for tok in re.findall(r"[0-9A-F]{24}", lm.group(1)))
        for field, allowed in SCALAR_FIELDS.items():
            sm = re.search(r"\n\t\t\t%s = ([0-9A-F]{24})" % field, body)
            if sm:
                contexts.append((sm.group(1), allowed))
    rm = re.search(r"(?m)^\trootObject = ([0-9A-F]{24});", text)
    if rm is None:
        errors.append("rootObject not found")
    else:
        contexts.append((rm.group(1), {"PBXProject"}))

    bad_ctx = [(tok, sorted(a), isa_map.get(tok)) for tok, a in contexts
               if isa_map.get(tok) not in a]
    if bad_ctx:
        errors.append("isa context mismatches (%d): %s"
                      % (len(bad_ctx), "; ".join("%s expects %s got %s" % bc for bc in bad_ctx)))

    n_groups = sum(1 for v in isa_map.values() if v == "PBXGroup")
    n_files = sum(1 for v in isa_map.values() if v == "PBXFileReference")
    info.append("defined objects: %d (groups=%d, fileRefs=%d, total UUIDs seen=%d)"
                % (len(isa_map), n_groups, n_files, len(all_tokens)))
    return errors, info


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------

def main():
    swift_files = collect_swift_files()
    groups, file_refs, build_files, sources_group, app_ref = build_model(swift_files)
    text = generate(groups, file_refs, build_files, sources_group, app_ref)

    os.makedirs(XCODEPROJ_DIR, exist_ok=True)
    with open(PBXPROJ_PATH, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.makedirs(os.path.dirname(WORKSPACE_PATH), exist_ok=True)
    with open(WORKSPACE_PATH, "w", encoding="utf-8") as fh:
        fh.write(WORKSPACE_XML)

    print("swift files under Sources/: %d" % len(swift_files))
    print("wrote: %s" % PBXPROJ_PATH)
    print("wrote: %s" % WORKSPACE_PATH)

    errors, info = verify(text)
    for line in info:
        print("[verify] %s" % line)
    if errors:
        for err in errors:
            print("[verify] ERROR: %s" % err, file=sys.stderr)
        print("gen_xcodeproj: self-verification FAILED", file=sys.stderr)
        return 1
    print("[verify] self-verification OK (brace balance, section order, no undefined UUID refs)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
