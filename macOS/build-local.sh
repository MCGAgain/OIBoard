#!/bin/bash
set -eu
cd "$(dirname "$0")"
xcodebuild -project OIBoard.xcodeproj -scheme OIBoard -configuration Release -derivedDataPath .build/DerivedData -destination "platform=macOS" CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual CODE_SIGN_ENTITLEMENTS=Resources/Local.entitlements SWIFT_ACTIVE_COMPILATION_CONDITIONS=LOCAL_ONLY COPY_PHASE_STRIP=NO -quiet build
ditto .build/DerivedData/Build/Products/Release/OIBoard.app .build/OIBoard.app
codesign --verify --deep --strict .build/OIBoard.app
du -sh .build/OIBoard.app