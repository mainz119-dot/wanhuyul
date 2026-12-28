# 완후율 채팅 대형 스티커 (OpenMoji)

이 폴더의 SVG 스티커는 **OpenMoji 15.1.0** 컬러 SVG 원본입니다.

- 원본: https://openmoji.org (https://github.com/hfg-gmuend/openmoji, npm `openmoji@15.1.0`, `color/svg/`)
- 라이선스: **CC BY-SA 4.0** — https://creativecommons.org/licenses/by-sa/4.0/
- 수정 내용: `<img>` 태그에서 144px 크기로 표시되도록 루트 `<svg>`에 `width="144" height="144"`를 추가하고, 파일 맨 앞에 저작권 주석을 넣고, 태그 사이 공백을 정리했습니다. 그림 자체는 원본과 같습니다.
- 목록: `manifest.json` (카테고리별 파일명 목록, 총 764종)

## 움직이는 한국어 스티커 (`anim/`, v8.8)

`anim/` 폴더에는 **Google Noto Animated Emoji**(CC BY 4.0, https://googlefonts.github.io/noto-emoji-animation/) 프레임에
Noto Sans KR Bold 문구 말풍선을 합성한 300×140 Animated WebP 60종이 있습니다.
채팅의 「✨ 움직이는 톡」 탭에서 원탭으로 보내며, 자세한 설명과 문구 목록은 `anim/README.md`에 있습니다.

채팅에서 스티커를 보내면 메시지 내용은 기존 이미지 메시지 형식인
`[IMAGE]:https://mainz119-dot.github.io/wanhuyul/stickers/<파일명>.svg`
(움직이는 스티커는 `.../stickers/anim/<파일명>.webp`)
로 저장됩니다. 그래서 새 버전 앱은 스티커를 크게 렌더링하고, 구버전 앱(APK v85 이하·웹 캐시)에서도
`[IMAGE]:` 형식의 사진 메시지로 그대로 표시됩니다.
