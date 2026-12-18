#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 6 -O -D CACHED Growth/GrowthData.swift Checks/Growth/ResizeBench.swift -o .build/resize-bench && .build/resize-bench
swiftc -swift-version 6 -O Core/BoardGlass.swift Growth/GrowthData.swift Growth/GrowthCharts.swift Checks/Plot/Offscreen.swift -o .build/offscreen && .build/offscreen
swiftc -swift-version 6 -O -D LOCAL_ONLY Shared/WidgetSnapshot.swift Checks/Widgets/SnapshotBench.swift -o .build/snapshot-bench && .build/snapshot-bench
