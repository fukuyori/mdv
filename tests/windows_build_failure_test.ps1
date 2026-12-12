$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$testRelative = "build-windows-script-tests\" + [guid]::NewGuid().ToString("N")
$testRoot = Join-Path $repoRoot $testRelative
$qtRoot = Join-Path $testRoot "qt"
$buildPath = Join-Path $testRoot "build"
$deployPath = Join-Path $testRoot "deploy"
$cmakePath = Join-Path $testRoot "cmake.exe"
$deployTool = Join-Path $qtRoot "bin\windeployqt.exe"
$builtExe = Join-Path $buildPath "mdv.exe"
$deployedExe = Join-Path $deployPath "mdv.exe"
$oldPath = $env:PATH
$state = @{ Failure = ""; Calls = [System.Collections.Generic.List[string]]::new() }

try {
    New-Item -ItemType Directory -Force $buildPath, $deployPath, (Split-Path -Parent $deployTool) | Out-Null
    # Existing executables reproduce the case where a failed build used to
    # continue and copy an old binary into the deployment directory.
    Set-Content -LiteralPath $cmakePath -Value "mock"
    Set-Content -LiteralPath $deployTool -Value "mock"
    Set-Content -LiteralPath $builtExe -Value "old build"

    Set-Item -Path ("Function:" + $cmakePath) -Value {
        $stage = if ($args[0] -eq "--build") { "build" } else { "configure" }
        $state.Calls.Add($stage)
        $global:LASTEXITCODE = if ($state.Failure -eq $stage) { 23 } else { 0 }
    }.GetNewClosure()
    Set-Item -Path ("Function:" + $deployTool) -Value {
        $state.Calls.Add("deploy")
        $global:LASTEXITCODE = if ($state.Failure -eq "deploy") { 24 } else { 0 }
    }.GetNewClosure()

    foreach ($failure in @("configure", "build", "deploy", "")) {
        $state.Failure = $failure
        $state.Calls.Clear()
        Set-Content -LiteralPath $deployedExe -Value "old deployment"
        $caught = $null
        $output = & {
            try {
                & (Join-Path $repoRoot "scripts\build-windows.ps1") `
                    -QtDir $qtRoot -CMake $cmakePath `
                    -BuildDir (Join-Path $testRelative "build") -DeployDir (Join-Path $testRelative "deploy")
            } catch {
                $script:caught = $_
            }
        } *>&1 | Out-String

        $expectedCalls = switch ($failure) {
            "configure" { "configure" }
            "build" { "configure,build" }
            default { "configure,build,deploy" }
        }
        if (($state.Calls -join ",") -ne $expectedCalls) {
            throw "Unexpected stages after '$failure' failure: $($state.Calls -join ',')"
        }
        if ($failure) {
            $expectedMessage = switch ($failure) {
                "configure" { "CMake configure failed with exit code 23.*" }
                "build" { "CMake build failed with exit code 23.*" }
                "deploy" { "windeployqt failed with exit code 24.*" }
            }
            if (-not $caught -or $caught.Exception.Message -notlike $expectedMessage) {
                throw "Expected '$expectedMessage', got '$caught'"
            }
            if ($output -match "Deployed:") {
                throw "Failed deployment was reported as successful."
            }
            if ($failure -in @("configure", "build")) {
                if ((Get-Content -LiteralPath $deployedExe -Raw).Trim() -ne "old deployment") {
                    throw "Failed build overwrote the deployment executable."
                }
                if ($output -match "Built:") {
                    throw "Failed build was reported as successful."
                }
            }
        } elseif ($caught -or $output -notmatch "Deployed:") {
            throw "Successful build and deployment failed: $caught"
        }
        Write-Host "PASS: $(if ($failure) { "$failure failure stops subsequent work" } else { 'success reaches deployment' })"
    }
} finally {
    $env:PATH = $oldPath
    Remove-Item -LiteralPath ("Function:" + $cmakePath), ("Function:" + $deployTool) -ErrorAction SilentlyContinue
    $resolvedTestRoot = [System.IO.Path]::GetFullPath($testRoot)
    $allowedRoot = [System.IO.Path]::GetFullPath((Join-Path $repoRoot "build-windows-script-tests")) + [System.IO.Path]::DirectorySeparatorChar
    if (-not $resolvedTestRoot.StartsWith($allowedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Unexpected test directory: $resolvedTestRoot"
    }
    if (Test-Path -LiteralPath $resolvedTestRoot) {
        Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
    }
}
