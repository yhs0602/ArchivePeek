"""앱과 확장의 Info.plist를 만든다. 지원 확장자를 바꾸려면 아래 두 목록만 고치면 된다."""
import plistlib, sys

APP, EXT = sys.argv[1:3]
BUNDLE_ID = "io.github.yhs0602.ArchivePeek"

# macOS가 이미 아는 형식
SYSTEM = """public.zip-archive com.pkware.zip-archive org.gnu.gnu-zip-archive org.gnu.gnu-zip-tar-archive
public.tar-archive org.gnu.gnu-tar-archive public.bzip2-archive public.tar-bzip2-archive
org.tukaani.xz-archive org.tukaani.tar-xz-archive public.z-archive org.7-zip.7-zip-archive
com.sun.java-archive com.sun.web-application-archive com.apple.itunes.ipa org.chromium.extension
com.microsoft.cab public.cpio-archive com.apple.xar-archive public.iso-image""".split()

# macOS가 모르는 형식: 식별자 → (이름, 확장자)
IMPORTED = {
    "com.rarlab.rar-archive": ("RAR 압축파일", ["rar"]),
    "org.archivepeek.zst": ("Zstandard 압축파일", ["zst", "tzst"]),
    "org.archivepeek.lz4": ("LZ4 압축파일", ["lz4"]),
    "org.archivepeek.lzma": ("LZMA 압축파일", ["lzma", "tlz", "lz"]),
    "org.archivepeek.lha": ("LHA 압축파일", ["lzh", "lha"]),
    "org.archivepeek.zipx": ("ZIPX 압축파일", ["zipx"]),
    "org.archivepeek.comic": ("만화책 압축파일", ["cbz", "cbr", "cb7"]),
    "com.google.android.apk": ("Android 앱", ["apk", "apks", "xapk"]),
    "org.archivepeek.package": ("소프트웨어 패키지", ["whl", "nupkg", "vsix", "xpi", "ear", "appx", "msix", "crate", "gem"]),
    "org.debian.deb-archive": ("Debian 패키지", ["deb"]),
    "com.redhat.rpm-archive": ("RPM 패키지", ["rpm"]),
}

common = {
    "CFBundleDevelopmentRegion": "ko",
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleShortVersionString": "1.0",
    "CFBundleVersion": "1",
    "CFBundleSupportedPlatforms": ["MacOSX"],
    "LSMinimumSystemVersion": "26.0",
}
app = common | {
    "CFBundleIdentifier": BUNDLE_ID,
    "CFBundleName": "ArchivePeek",
    "CFBundleExecutable": "ArchivePeek",
    "CFBundlePackageType": "APPL",
    "NSPrincipalClass": "NSApplication",
    "NSHighResolutionCapable": True,
    "UTImportedTypeDeclarations": [
        {"UTTypeIdentifier": uti, "UTTypeDescription": name, "UTTypeConformsTo": ["public.data", "public.archive"],
         "UTTypeTagSpecification": {"public.filename-extension": exts}}
        for uti, (name, exts) in IMPORTED.items()
    ],
}
ext = common | {
    "CFBundleIdentifier": BUNDLE_ID + ".QuickLook",
    "CFBundleName": "ArchivePeekQuickLook",
    "CFBundleDisplayName": "ArchivePeek",
    "CFBundleExecutable": "ArchivePeekQuickLook",
    "CFBundlePackageType": "XPC!",
    "NSExtension": {
        "NSExtensionPointIdentifier": "com.apple.quicklook.preview",
        "NSExtensionPrincipalClass": "PreviewViewController",
        "NSExtensionAttributes": {"QLSupportedContentTypes": SYSTEM + list(IMPORTED), "QLSupportsSearchableItems": False},
    },
}
for path, data in ((APP, app), (EXT, ext)):
    with open(path, "wb") as f:
        plistlib.dump(data, f)
