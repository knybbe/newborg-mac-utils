# Third-party notices

Newborg Mac Utils is licensed under the MIT License (see [LICENSE](LICENSE)).
Copyright (c) 2026 Kim Nyberg.

## Dependencies

None. The Swift package has no third-party dependencies (`Package.swift` lists no packages), and
the app uses only Apple system frameworks (AppKit, SwiftUI, ApplicationServices, ScreenCaptureKit,
CoreGraphics, IOKit and similar) that ship with macOS. The app bundles no fonts; the app icon is
original artwork drawn by `scripts/make-icon.swift`.

## Adapted code: MacScreenshot (same author)

The Screenshot module reuses code from MacScreenshot by the same author
(<https://github.com/knybbe/MacScreenshot>, commit `cf35b0016095c7d69cb7ca9f0d758d41de76cb55`):
`AspectRatio.swift`, `ResizeMode.swift`, `WindowSizePreset.swift`, `WindowFrameCalculator.swift`
and their tests.

```
MIT License

Copyright (c) 2026 knybbe

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Window Menu

The Window Menu module is an original clean-room implementation written for this project.
No code from MacWinMenu is included.
