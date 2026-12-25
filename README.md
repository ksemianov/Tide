# Tide

Tide is an iPhone demo of GPU image inpainting. Pick a photo, paint over the object you want to remove, tap **Erase**, then save the result as a new photo. The Swift and Metal code runs on the device.

![The original photo, mask, and result. The bottom row shows the two walkers and their shadows up close.](Results/beach.jpg)

Photo by Alex Ortlieb, [People enjoying beach walk](https://commons.wikimedia.org/wiki/File:People_enjoying_beach_walk_%28Unsplash%29.jpg), [CC0](https://creativecommons.org/publicdomain/zero/1.0/).

## Run the demo

1. Open `Tide.xcodeproj` in Xcode. Select the Tide scheme and an iPhone running iOS 18 or later.
2. In Signing & Capabilities, select your development team and replace the example bundle identifier with a unique one. Do the same for the Flow target if you run UI tests.
3. Build and run. Choose a photo from your library. Allow access to add photos when saving.

The demo needs no benchmark files. Keep local signing changes out of commits.

## How it works

[Engine.swift](Engine.swift) builds an image pyramid around the mask. [Match.metal](Match.metal) searches for matching patches from coarse to fine. The search stops at half the original width and height. The final pass doubles the offsets and samples the original image. It combines overlapping matches by confidence. Repeated textures and broken edges can still be visible.

The implementation draws on [PatchMatch by Barnes et al.](https://grail.cs.washington.edu/wp-content/uploads/2015/08/barnes2009par.pdf) and [Non-Local Patch-Based Image Inpainting by Newson et al.](https://www.ipol.im/pub/art/2017/189/article.pdf).

## Measurements on an iPhone 16 Pro

| 12 MP input | Median | 95th percentile |
| --- | ---: | ---: |
| [Beach](Results/beach.json) | 13.26 ms | 17.39 ms |
| [Desert road](Results/street.json) | 7.97 ms | 8.27 ms |
| [Office](Results/park.json) | 9.11 ms | 9.42 ms |

Each result covers 50 edits with a fixed mask in a Release build. Timing includes GPU completion and full-resolution output creation.

[Repeat the benchmark](Cases/Sources.md#repeat-the-benchmark) or [run the UI test](Cases/Sources.md#ui-test).

## License

The code and documentation use the [MIT License](LICENSE). See [photo credits and terms](Cases/Sources.md) for the test images.
