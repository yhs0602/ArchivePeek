# ArchivePeek

Finder에서 압축파일을 고르고 **스페이스바**를 누르면, 풀지 않고도 내용물이 보이는 macOS Quick Look 확장입니다.

*A macOS Quick Look extension that shows what's inside an archive when you press Space. The UI is in Korean.*

![ZIP 파일 미리보기](docs/preview.png)

## 설치

macOS 26 이상이 필요합니다. 설치할 때 직접 빌드하므로 Xcode 또는 Command Line Tools(Swift 6.2 이상)도 필요합니다.

```bash
brew install yhs0602/archivepeek/archivepeek
archivepeek-register
```

소스에서 바로 설치하려면:

```bash
brew install zstd lz4
git clone https://github.com/yhs0602/ArchivePeek.git
cd ArchivePeek
./build.sh install
```

미리보기가 안 뜨면 시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램 → 훑어보기에서 ArchivePeek을 켜 주세요.

## 보이는 것

- 압축 크기, 풀었을 때 크기, 절약률, 파일·폴더 수, 최근 수정일
- 이미지·동영상·문서·코드 등 종류별 용량 막대
- 폴더 트리와 파일별 크기·수정일 (ZIP 계열은 파일별 압축 후 크기도)
- 암호 필요, 손상, 폴더 밖으로 풀리는 위험 경로, 압축 폭탄 의심 경고
- 단일 압축 파일(`.gz`, `.zst` 등)은 안의 텍스트 앞부분
- CP949·Shift-JIS·GB18030 파일명 자동 판별

## 지원 형식

| 종류 | 확장자 |
|---|---|
| 압축파일 | zip, zipx, 7z, rar, tar, gz, bz2, xz, zst, lz4, lzma, lz, Z, cab, lzh, cpio, xar, iso |
| 패키지 | jar, war, ear, apk, ipa, deb, rpm, whl, nupkg, vsix, xpi, crx, appx, msix, gem, crate |
| 만화책 | cbz, cbr, cb7 |

RAR5, lzh, cab, rpm은 읽도록 만들었지만 실제 파일로 테스트하지 못했습니다. `.alz`와 `.egg`는 지원하지 않습니다.

## 동작 방식

- ZIP은 중앙 디렉터리만 읽습니다. 나머지는 macOS에 들어 있는 libarchive로 읽고, zst·lz4는 정적으로 링크한 라이브러리로 풉니다.
- 압축된 tar처럼 전체를 풀어야 목록이 나오는 파일은 3초까지만 읽고, 어디까지 읽었는지 표시합니다.
- 확장은 샌드박스 안에서 읽기 전용으로 동작하며 네트워크 권한이 없습니다.

지원 확장자를 바꾸려면 `make_plists.py`의 목록을 고치면 됩니다. 앱 실행 파일에 `--dump 파일`을 주면 판독 결과를 텍스트로 볼 수 있습니다.

## 라이선스

[MIT](LICENSE)
