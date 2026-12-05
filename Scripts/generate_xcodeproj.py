#!/usr/bin/env python3
"""Generates a native Xcode project (Sonora.xcodeproj) sharing the exact Sources/ and Resources/ tree."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = ROOT / "Sonora.xcodeproj"
SCHEMES_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"


def oid(seed: str) -> str:
    return hashlib.md5(seed.encode("utf-8")).hexdigest()[:24].upper()


def q(value: str) -> str:
    if value == "" or any(ch in value for ch in ' \t\n/\\$-()=+;"\''):
        escaped = value.replace("\\", "\\\\").replace('"', '\\"')
        return f'"{escaped}"'
    return value


def format_settings(settings: dict[str, object], indent: str = "\t\t\t\t") -> str:
    lines: list[str] = []
    for k in sorted(settings.keys()):
        v = settings[k]
        if isinstance(v, list):
            lines.append(f"{indent}{k} = (")
            for item in v:
                lines.append(f"{indent}\t{q(str(item))},")
            lines.append(f"{indent});")
        else:
            lines.append(f"{indent}{k} = {q(str(v))};")
    return "\n".join(lines)


def collect_sources(rel_dir: str, exts: tuple[str, ...]) -> list[str]:
    base = ROOT / rel_dir
    files: list[str] = []
    for p in sorted(base.rglob("*")):
        if p.is_file() and p.suffix.lower() in exts:
            files.append(p.relative_to(ROOT).as_posix())
    return files


def file_type_for(path: str) -> str:
    if path.endswith(".swift"):
        return "sourcecode.swift"
    if path.endswith(".c"):
        return "sourcecode.c.c"
    if path.endswith(".h"):
        return "sourcecode.c.h"
    if path.endswith(".plist"):
        return "text.plist.xml"
    if path.endswith(".icns"):
        return "image.icns"
    if path.endswith(".modulemap"):
        return "text"
    return "folder"


def main() -> None:
    PROJ_DIR.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)

    target_defs = [
        {
            "name": "SonoraAudioBridge",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraAudioBridge.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraAudioBridge", (".c",)),
            "headers": collect_sources("Sources/SonoraAudioBridge", (".h", ".modulemap")),
            "deps": [],
            "resources": [],
            "settings": {
                "CLANG_C_LANGUAGE_STANDARD": "gnu11",
                "DEFINES_MODULE": "YES",
                "HEADER_SEARCH_PATHS": ["$(inherited)", "/opt/homebrew/opt/ffmpeg/include", "$(SRCROOT)/Sources/SonoraAudioBridge/include"],
                "MODULEMAP_FILE": "Sources/SonoraAudioBridge/include/module.modulemap",
                "PRODUCT_NAME": "SonoraAudioBridge",
                "SKIP_INSTALL": "YES",
            },
        },
        {
            "name": "SonoraCore",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraCore.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraCore", (".swift",)),
            "headers": [],
            "deps": [],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraCore",
                "SKIP_INSTALL": "YES",
            },
        },
        {
            "name": "SonoraData",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraData.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraData", (".swift",)),
            "headers": [],
            "deps": ["SonoraCore"],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraData",
                "SKIP_INSTALL": "YES",
            },
        },
        {
            "name": "SonoraAudio",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraAudio.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraAudio", (".swift",)),
            "headers": [],
            "deps": ["SonoraCore", "SonoraAudioBridge"],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraAudio",
                "SKIP_INSTALL": "YES",
                "SWIFT_INCLUDE_PATHS": ["$(inherited)", "$(SRCROOT)/Sources/SonoraAudioBridge/include"],
            },
        },
        {
            "name": "SonoraLibrary",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraLibrary.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraLibrary", (".swift",)),
            "headers": [],
            "deps": ["SonoraCore", "SonoraData", "SonoraAudioBridge"],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraLibrary",
                "SKIP_INSTALL": "YES",
                "SWIFT_INCLUDE_PATHS": ["$(inherited)", "$(SRCROOT)/Sources/SonoraAudioBridge/include"],
            },
        },
        {
            "name": "SonoraLyrics",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraLyrics.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraLyrics", (".swift",)),
            "headers": [],
            "deps": ["SonoraCore"],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraLyrics",
                "SKIP_INSTALL": "YES",
            },
        },
        {
            "name": "SonoraPlugins",
            "product_type": "com.apple.product-type.library.static",
            "product_name": "libSonoraPlugins.a",
            "explicit_type": "archive.ar",
            "sources": collect_sources("Sources/SonoraPlugins", (".swift",)),
            "headers": [],
            "deps": ["SonoraCore", "SonoraData", "SonoraLyrics"],
            "resources": [],
            "settings": {
                "DEFINES_MODULE": "YES",
                "PRODUCT_NAME": "SonoraPlugins",
                "SKIP_INSTALL": "YES",
            },
        },
        {
            "name": "Sonora",
            "product_type": "com.apple.product-type.application",
            "product_name": "Sonora.app",
            "explicit_type": "wrapper.application",
            "sources": collect_sources("Sources/SonoraApp", (".swift",)),
            "headers": [],
            "deps": [
                "SonoraAudioBridge",
                "SonoraCore",
                "SonoraData",
                "SonoraAudio",
                "SonoraLibrary",
                "SonoraLyrics",
                "SonoraPlugins",
            ],
            "resources": ["Resources/AppIcon.icns", "Resources/SamplePlugins"],
            "settings": {
                "CODE_SIGN_IDENTITY": "-",
                "CODE_SIGN_STYLE": "Manual",
                "COMBINE_HIDPI_IMAGES": "YES",
                "CURRENT_PROJECT_VERSION": "1",
                "ENABLE_APP_SANDBOX": "NO",
                "ENABLE_HARDENED_RUNTIME": "NO",
                "EXECUTABLE_NAME": "Sonora",
                "GENERATE_INFOPLIST_FILE": "NO",
                "HEADER_SEARCH_PATHS": ["$(inherited)", "/opt/homebrew/opt/ffmpeg/include", "$(SRCROOT)/Sources/SonoraAudioBridge/include"],
                "INFOPLIST_FILE": "Resources/Info.plist",
                "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks", "/opt/homebrew/opt/ffmpeg/lib"],
                "LIBRARY_SEARCH_PATHS": ["$(inherited)", "/opt/homebrew/opt/ffmpeg/lib"],
                "MARKETING_VERSION": "1.0.0",
                "OTHER_LDFLAGS": ["$(inherited)", "-lavformat", "-lavcodec", "-lswresample", "-lavutil", "-lsqlite3", "-lz"],
                "PRODUCT_BUNDLE_IDENTIFIER": "com.sonora.player",
                "PRODUCT_NAME": "Sonora",
                "SWIFT_EMIT_LOC_STRINGS": "NO",
            },
        },
    ]

    pbx_build_files: list[str] = []
    pbx_file_refs: list[str] = []
    pbx_frameworks_phases: list[str] = []
    pbx_resources_phases: list[str] = []
    pbx_sources_phases: list[str] = []
    pbx_native_targets: list[str] = []
    pbx_container_proxies: list[str] = []
    pbx_target_deps: list[str] = []
    pbx_build_configs: list[str] = []
    pbx_config_lists: list[str] = []

    project_id = oid("project:Sonora")
    main_group_id = oid("group:main")
    products_group_id = oid("group:Products")
    sources_group_id = oid("group:Sources")
    resources_group_id = oid("group:Resources")
    proj_cfg_list_id = oid("cfglist:project")
    proj_dbg_cfg_id = oid("cfg:project:Debug")
    proj_rel_cfg_id = oid("cfg:project:Release")

    target_id_by_name = {t["name"]: oid(f"target:{t['name']}") for t in target_defs}
    product_ref_by_name = {t["name"]: oid(f"product:{t['name']}") for t in target_defs}

    # Build a clean nested group hierarchy for source/resource paths
    group_children: dict[str, list[str]] = {
        main_group_id: [sources_group_id, resources_group_id, products_group_id],
        sources_group_id: [],
        resources_group_id: [],
        products_group_id: [],
    }
    group_names: dict[str, str] = {
        sources_group_id: "Sources",
        resources_group_id: "Resources",
        products_group_id: "Products",
    }

    registered_file_refs: set[str] = set()

    def ensure_file_ref(rel_path: str, explicit_file_type: str | None = None) -> str:
        ref_id = oid(f"fileref:{rel_path}")
        if ref_id in registered_file_refs:
            return ref_id
        registered_file_refs.add(ref_id)

        parts = rel_path.split("/")
        parent_id = main_group_id
        if parts[0] == "Sources":
            parent_id = sources_group_id
            subparts = parts[1:-1]
        elif parts[0] == "Resources":
            parent_id = resources_group_id
            subparts = parts[1:-1]
        else:
            subparts = parts[:-1]

        acc = parts[0]
        for folder in subparts:
            acc = f"{acc}/{folder}"
            gid = oid(f"group:{acc}")
            if gid not in group_children:
                group_children[gid] = []
                group_names[gid] = folder
                group_children[parent_id].append(gid)
            parent_id = gid

        group_children[parent_id].append(ref_id)
        ftype = explicit_file_type or file_type_for(rel_path)
        name = parts[-1]
        pbx_file_refs.append(
            f"\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = {q(name)}; path = {q(rel_path)}; sourceTree = \"<group>\"; }};"
        )
        return ref_id

    ensure_file_ref("Resources/Info.plist", "text.plist.xml")

    for t in target_defs:
        tname = str(t["name"])
        tid = target_id_by_name[tname]
        prod_ref = product_ref_by_name[tname]
        prod_name = str(t["product_name"])
        explicit_type = str(t["explicit_type"])

        group_children[products_group_id].append(prod_ref)
        pbx_file_refs.append(
            f"\t\t{prod_ref} /* {prod_name} */ = {{isa = PBXFileReference; explicitFileType = {explicit_type}; includeInIndex = 0; path = {q(prod_name)}; sourceTree = BUILT_PRODUCTS_DIR; }};"
        )

        # Sources phase
        src_build_ids: list[str] = []
        for src in t["sources"]:
            fref = ensure_file_ref(src)
            bid = oid(f"buildfile:{tname}:{src}")
            src_build_ids.append(bid)
            pbx_build_files.append(f"\t\t{bid} /* {Path(src).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {Path(src).name} */; }};")

        for hdr in t["headers"]:
            ensure_file_ref(hdr)

        src_phase_id = oid(f"phase:sources:{tname}")
        src_list_str = "\n".join(f"\t\t\t\t{bid}," for bid in src_build_ids)
        pbx_sources_phases.append(
            f"\t\t{src_phase_id} /* Sources */ = {{\n\t\t\tisa = PBXSourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{src_list_str}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"
        )

        # Frameworks phase (only app links the static libraries cleanly; static libs also list nothing needed)
        fw_build_ids: list[str] = []
        dep_ids: list[str] = []
        for dep in t["deps"]:
            dep_tid = target_id_by_name[dep]
            proxy_id = oid(f"proxy:{tname}:{dep}")
            tdep_id = oid(f"tdep:{tname}:{dep}")
            dep_ids.append(tdep_id)
            pbx_container_proxies.append(
                f"\t\t{proxy_id} /* PBXContainerItemProxy */ = {{\n\t\t\tisa = PBXContainerItemProxy;\n\t\t\tcontainerPortal = {project_id} /* Project object */;\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = {dep_tid};\n\t\t\tremoteInfo = {q(dep)};\n\t\t}};"
            )
            pbx_target_deps.append(
                f"\t\t{tdep_id} /* PBXTargetDependency */ = {{\n\t\t\tisa = PBXTargetDependency;\n\t\t\ttarget = {dep_tid} /* {dep} */;\n\t\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;\n\t\t}};"
            )
            if t["product_type"] == "com.apple.product-type.application":
                dep_prod = product_ref_by_name[dep]
                fbid = oid(f"fw:{tname}:{dep}")
                fw_build_ids.append(fbid)
                pbx_build_files.append(f"\t\t{fbid} /* {dep} in Frameworks */ = {{isa = PBXBuildFile; fileRef = {dep_prod}; }};")

        fw_phase_id = oid(f"phase:frameworks:{tname}")
        fw_list_str = "\n".join(f"\t\t\t\t{bid}," for bid in fw_build_ids)
        pbx_frameworks_phases.append(
            f"\t\t{fw_phase_id} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{fw_list_str}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"
        )

        # Resources phase
        res_build_ids: list[str] = []
        for res in t["resources"]:
            fref = ensure_file_ref(res, "folder" if (ROOT / res).is_dir() else None)
            rbid = oid(f"res:{tname}:{res}")
            res_build_ids.append(rbid)
            pbx_build_files.append(f"\t\t{rbid} /* {Path(res).name} in Resources */ = {{isa = PBXBuildFile; fileRef = {fref} /* {Path(res).name} */; }};")

        phase_refs = [src_phase_id, fw_phase_id]
        if res_build_ids:
            res_phase_id = oid(f"phase:resources:{tname}")
            res_list_str = "\n".join(f"\t\t\t\t{bid}," for bid in res_build_ids)
            pbx_resources_phases.append(
                f"\t\t{res_phase_id} /* Resources */ = {{\n\t\t\tisa = PBXResourcesBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n{res_list_str}\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};"
            )
            phase_refs.append(res_phase_id)

        # Target build configs
        cfg_list_id = oid(f"cfglist:{tname}")
        dbg_cfg_id = oid(f"cfg:{tname}:Debug")
        rel_cfg_id = oid(f"cfg:{tname}:Release")
        base_settings = dict(t["settings"])

        dbg_settings = dict(base_settings)
        rel_settings = dict(base_settings)
        pbx_build_configs.append(
            f"\t\t{dbg_cfg_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{format_settings(dbg_settings)}\n\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};"
        )
        pbx_build_configs.append(
            f"\t\t{rel_cfg_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{format_settings(rel_settings)}\n\t\t\t}};\n\t\t\tname = Release;\n\t\t}};"
        )
        pbx_config_lists.append(
            f"\t\t{cfg_list_id} /* Build configuration list for PBXNativeTarget \"{tname}\" */ = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{dbg_cfg_id} /* Debug */,\n\t\t\t\t{rel_cfg_id} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};"
        )

        phases_str = "\n".join(f"\t\t\t\t{pid}," for pid in phase_refs)
        deps_str = "\n".join(f"\t\t\t\t{did}," for did in dep_ids)
        pbx_native_targets.append(
            f"\t\t{tid} /* {tname} */ = {{\n\t\t\tisa = PBXNativeTarget;\n\t\t\tbuildConfigurationList = {cfg_list_id};\n\t\t\tbuildPhases = (\n{phases_str}\n\t\t\t);\n\t\t\tbuildRules = (\n\t\t\t);\n\t\t\tdependencies = (\n{deps_str}\n\t\t\t);\n\t\t\tname = {q(tname)};\n\t\t\tproductName = {q(tname)};\n\t\t\tproductReference = {prod_ref} /* {prod_name} */;\n\t\t\tproductType = {q(str(t['product_type']))};\n\t\t}};"
        )

    # Project-level build configurations
    common_proj = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "27.0",
        "SDKROOT": "macosx",
        "SWIFT_VERSION": "6.0",
    }
    dbg_proj = {
        **common_proj,
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": ["DEBUG", "$(inherited)"],
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }
    rel_proj = {
        **common_proj,
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
    }

    pbx_build_configs.append(
        f"\t\t{proj_dbg_cfg_id} /* Debug */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{format_settings(dbg_proj)}\n\t\t\t}};\n\t\t\tname = Debug;\n\t\t}};"
    )
    pbx_build_configs.append(
        f"\t\t{proj_rel_cfg_id} /* Release */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{format_settings(rel_proj)}\n\t\t\t}};\n\t\t\tname = Release;\n\t\t}};"
    )
    pbx_config_lists.append(
        f"\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject \"Sonora\" */ = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{proj_dbg_cfg_id} /* Debug */,\n\t\t\t\t{proj_rel_cfg_id} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};"
    )

    # Groups section
    pbx_groups: list[str] = []
    for gid, children in group_children.items():
        children_str = "\n".join(f"\t\t\t\t{cid}," for cid in children)
        if gid == main_group_id:
            pbx_groups.append(
                f"\t\t{gid} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{children_str}\n\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t}};"
            )
        else:
            gname = group_names.get(gid, "Group")
            pbx_groups.append(
                f"\t\t{gid} /* {gname} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n{children_str}\n\t\t\t);\n\t\t\tname = {q(gname)};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};"
            )

    targets_list_str = "\n".join(f"\t\t\t\t{target_id_by_name[t['name']]} /* {t['name']} */," for t in target_defs)

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(pbx_build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
{chr(10).join(pbx_container_proxies)}
/* End PBXContainerItemProxy section */

/* Begin PBXFileReference section */
{chr(10).join(pbx_file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
{chr(10).join(pbx_frameworks_phases)}
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
{chr(10).join(pbx_groups)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
{chr(10).join(pbx_native_targets)}
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id};
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = zh_CN;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tzh_CN,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
{targets_list_str}
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{chr(10).join(pbx_resources_phases)}
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{chr(10).join(pbx_sources_phases)}
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
{chr(10).join(pbx_target_deps)}
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{chr(10).join(pbx_build_configs)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{chr(10).join(pbx_config_lists)}
/* End XCConfigurationList section */

\t}};
\trootObject = {project_id} /* Project object */;
}}
"""
    (PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    app_tid = target_id_by_name["Sonora"]
    xcscheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_tid}"
               BuildableName = "Sonora.app"
               BlueprintName = "Sonora"
               ReferencedContainer = "container:Sonora.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_tid}"
            BuildableName = "Sonora.app"
            BlueprintName = "Sonora"
            ReferencedContainer = "container:Sonora.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_tid}"
            BuildableName = "Sonora.app"
            BlueprintName = "Sonora"
            ReferencedContainer = "container:Sonora.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (SCHEMES_DIR / "Sonora.xcscheme").write_text(xcscheme, encoding="utf-8")
    print(f"Generated {PROJ_DIR}")


if __name__ == "__main__":
    main()
