#!/bin/bash
# Renders the icon ideas: play/<name>.png is the 512 px square for Google Play, ios/<name>-<look>.png is how iOS shows the Icon Composer document.
set -euo pipefail; cd "$(dirname "$0")"; mkdir -p play ios
tool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
cat > /tmp/svg2png.$$.swift <<'S'
import AppKit
let a = CommandLine.arguments, w = Int(a[3])!, h = Int(a[4])!, image = NSImage(contentsOfFile: a[1])!
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); NSGraphicsContext.current!.imageInterpolation = .high
image.draw(in: NSRect(x: 0, y: 0, width: w, height: h)); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
S
swiftc -O /tmp/svg2png.$$.swift -o /tmp/svg2png.$$; trap 'rm -f /tmp/svg2png.$$ /tmp/svg2png.$$.swift' EXIT
for i in *.icon; do n="${i%.icon}"
  /tmp/svg2png.$$ "$n.svg" "play/$n.png" 512 512 &
  for look in Default Dark TintedLight; do "$tool" "$i" --export-image --output-file "ios/$n-$look.png" --platform iOS --rendition $look --width 512 --height 512 --scale 1 >/dev/null & done
done; wait
# The chosen icon goes into both apps.
res=../../android/app/src/main/res/mipmap-xxxhdpi
for side in back front; do /tmp/svg2png.$$ "android-$side.svg" "$res/icon_$side.png" 432 432; done
rm -rf ../../App/AppIcon.icon; cp -R 3-snow-belly.icon ../../App/AppIcon.icon
