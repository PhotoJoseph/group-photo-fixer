#!/bin/sh
# Writes DuoRegionReader.swift for the SDK this build is using.
# The iOS 26.5 SDK has no GeometryProxy.reservedRegions method. A later SDK
# that declares it gets the real hinge reader. Either way the size-class
# layout in LayoutGuide stays in the app.
set -eu

out="${SCRIPT_OUTPUT_FILE_0:-}"
if [ -z "$out" ]; then
  echo "SCRIPT_OUTPUT_FILE_0 is not set" >&2
  exit 1
fi
mkdir -p "$(dirname "$out")"

sdk="${SDKROOT:-}"
found=0
if [ -n "$sdk" ]; then
  for file in \
    "$sdk/System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/"*.swiftinterface \
    "$sdk/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/"*.swiftinterface
  do
    if [ -f "$file" ] && /usr/bin/grep -q -F "func reservedRegions" "$file"; then
      found=1
      break
    fi
  done
fi

if [ "$found" -eq 1 ]; then
  cat > "$out" << 'EOF'
import SwiftUI

enum DuoRegionReader {
    static func division(in proxy: GeometryProxy) -> DivisionBox? {
        guard #available(iOS 27.1, *) else { return nil }
        guard let region = proxy.reservedRegions(kind: .division).first(where: \.isActive) else { return nil }
        let frame = region.frame
        guard frame.width > 0.5, frame.height > 0.5 else { return nil }
        return DivisionBox(
            x: Double(frame.minX),
            y: Double(frame.minY),
            width: Double(frame.width),
            height: Double(frame.height)
        )
    }
}
EOF
else
  cat > "$out" << 'EOF'
import SwiftUI

enum DuoRegionReader {
    static func division(in proxy: GeometryProxy) -> DivisionBox? {
        // This SDK has no reserved-region hinge API. The window size and the
        // horizontal size class choose the layout.
        _ = proxy
        return nil
    }
}
EOF
fi
