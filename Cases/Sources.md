# Test photos

Each JPEG has 11,996,376 pixels. The PNG with the same name is a hand-traced, 8-bit grayscale mask. White marks the area to erase. The masks use fixed image coordinates so each run gets the same input.

| File | Source | Test size | Area to erase |
| --- | --- | --- | --- |
| beach.jpg | [People enjoying beach walk](https://commons.wikimedia.org/wiki/File:People_enjoying_beach_walk_%28Unsplash%29.jpg) by Alex Ortlieb, [CC0](https://creativecommons.org/publicdomain/zero/1.0/), 7013 × 4677 | 4242 × 2828 | Two walkers ahead and their shadows |
| street.jpg | [Desert road on Unsplash](https://images.unsplash.com/photo-1500530855697-b586d89ba3ee), 3648 × 5472 | 2828 × 4242 | Two traffic cones on the left shoulder |
| park.jpg | [Office on Unsplash](https://images.unsplash.com/photo-1497215728101-856f4ea42174), 5472 × 3648 | 4242 × 2828 | Phone beside the laptop |

The repository includes the resized beach photo and all three masks. To run the complete benchmark, prepare the two additional photos locally. Run these commands from the repository root with curl and ImageMagick installed. The masks require the original framing, so do not crop the images.

```sh
curl -fL 'https://images.unsplash.com/photo-1500530855697-b586d89ba3ee' -o /tmp/tide-road.jpg
curl -fL 'https://images.unsplash.com/photo-1497215728101-856f4ea42174' -o /tmp/tide-office.jpg
magick /tmp/tide-road.jpg -auto-orient -resize '2828x4242!' -quality 97 Cases/street.jpg
magick /tmp/tide-office.jpg -auto-orient -resize '4242x2828!' -quality 97 Cases/park.jpg
```

The downloaded images and their outputs are excluded from Git. Re-encoding can change individual pixels. See the [Unsplash license](https://unsplash.com/license) before reusing those images.

## Repeat the benchmark

These are measurements from the original experiment. [Benchmark.swift](../Benchmark.swift) runs five warm-ups and 50 timed edits per fixed mask. The timer includes GPU completion and full-resolution output creation. It excludes photo decoding, user interaction and saving. Times depend on the mask and device.

Prepare all three input pairs as described above. Install the app, quit it, then use the following commands from the repository root. Set `DEVICE` to the identifier from `xcrun devicectl list devices` and `BUNDLE` to your app’s bundle identifier.

```sh
xcrun devicectl device copy to --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier "$BUNDLE" --source Cases --destination Documents/Cases
```

In the Tide scheme, set Run to Release, disable **Debug executable**, and add the launch argument `-benchmark`. Run the app. After the edits finish, copy the output to a separate directory.

```sh
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier "$BUNDLE" --source Documents/Results --destination LocalResults
```

Check that `LocalResults/status` contains `complete`. Remove the argument before using the editor normally.

## UI test

Use a dedicated test device or an empty test library. [FlowTests.swift](../FlowTests.swift) can grant permission to add photos, add the beach photo on first launch, select the first thumbnail, and save an edited copy. On later runs that thumbnail may be a different photo. Load the beach file into the app container as described above before running the test.
