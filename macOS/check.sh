#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build/checks
check() {
  local name="$1"; shift
  swiftc -swift-version 6 "$@" -o ".build/checks/$name"
  ".build/checks/$name"
}
check core Core/API.swift Checks/Core/Smoke.swift
check credentials Core/API.swift Core/Vault.swift Checks/Auth/Scope.swift
check shell -parse-as-library Checks/Core/Shell.swift
check workspace Core/WorkspaceState.swift Checks/Core/RefreshCheck.swift
check glass Core/BoardGlass.swift Checks/Core/Glass.swift
check refresh -D LOCAL_ONLY Core/API.swift Growth/GrowthData.swift Events/EventModel.swift Shared/WidgetSnapshot.swift Widgets/WidgetsBridge.swift Checks/Growth/RefreshCheck.swift
check mistake-editor Records/RecordModels.swift Records/MistakeEditor.swift Checks/Records/MistakeEditorCheck.swift
check appearance Core/BoardGlass.swift Checks/Core/Appearance.swift
check growth Growth/GrowthData.swift Checks/Growth/GrowthCheck.swift
check plot Core/BoardGlass.swift Growth/GrowthData.swift Growth/GrowthCharts.swift Checks/Plot/PlotCheck.swift
check events Events/EventModel.swift Checks/Events/PlanCheck.swift
check menu Core/WorkspaceState.swift Core/BoardGlass.swift Growth/GrowthData.swift Growth/GrowthCharts.swift Events/EventModel.swift Events/EventViews.swift Checks/Events/Stub.swift Checks/Events/MenuCheck.swift
check records Records/RecordModels.swift Checks/Records/main.swift
check accounts Accounts/AccountInput.swift Checks/Accounts/AccountChecks.swift
check widget Shared/WidgetSnapshot.swift Checks/Widgets/WidgetChecks.swift
