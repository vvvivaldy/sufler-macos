# Sufler website

**English** · [Русский](README.ru.md) · [Live site](https://sufler-mac.vercel.app/)

The public guide is in Russian, matching the macOS interface. The landing page uses plain HTML, CSS and JavaScript. It needs no package install, browser permissions or API keys. The film uses a fictional call, an animated answer, screenshots from this project, and an original instrumental soundtrack. It illustrates the workflow. The cut does not measure live response times.

## Preview

From this directory, run `python3 -m http.server 8080 --bind 127.0.0.1 --directory public`. Open [the local page](http://127.0.0.1:8080/). The static copy contains the release list and download URLs even without JavaScript. Video playback starts only on request.

## Production

Use `Website` as the Vercel project root, with the Other preset, output directory `public` and no build step. The serverless function in `api/releases.js` checks the public GitHub release feed and caches the result for 15 minutes. A newer stable tag `vX.Y.Z` appears automatically when both `Sufler-X.Y.Z.dmg` and its matching `.sha256` file are uploaded. URLs are built only for this repository. No visitor data is sent to the release feed.

For each release, update the static fallback in `public/index.html`, add a short Russian summary, refresh changed screenshots and redeploy. Verify the installer against the release checksum. Try the four setup steps, phone navigation and seeking in the video. Keep the site address in the social tags and the film in sync if you move it.

The locally served Onest fonts include [their OFL license](public/fonts/OFL.txt).
