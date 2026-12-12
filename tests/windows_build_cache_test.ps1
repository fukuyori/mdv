$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'scripts\windows-build-cache.ps1')
$testRoot = Join-Path $repoRoot ('build-windows-script-tests\' + [guid]::NewGuid().ToString('N'))
$buildPath = Join-Path $testRoot 'build'
$qtPrefix = Join-Path $testRoot 'qt'
$qtDir = Join-Path $qtPrefix 'lib\cmake\Qt6'
$compiler = Join-Path $testRoot 'cl.exe'
$cachePath = Join-Path $buildPath 'CMakeCache.txt'
$tools = @{ CMAKE_C_COMPILER = $compiler; CMAKE_CXX_COMPILER = $compiler }

function Write-TestCache {
    param([hashtable]$Overrides = @{})
    $values = @{
        CMAKE_HOME_DIRECTORY = $repoRoot
        Qt6_DIR = $qtDir
        CMAKE_GENERATOR = 'Ninja'
        CMAKE_C_COMPILER = $compiler
        CMAKE_CXX_COMPILER = $compiler
        Vulkan_LIBRARY = 'Vulkan_LIBRARY-NOTFOUND'
        CMAKE_INSTALL_PREFIX = (Join-Path $testRoot 'not-created-install-destination')
    }
    foreach ($key in $Overrides.Keys) { $values[$key] = $Overrides[$key] }
    $values.Keys | ForEach-Object { "${_}:STRING=$($values[$_])" } |
        Set-Content -LiteralPath $cachePath
}

function Get-TestReasons {
    @(Get-BuildCacheRefreshReasons -BuildPath $buildPath -SourcePath $repoRoot `
        -QtPrefix $qtPrefix -Generator 'Ninja' -SelectedTools $tools)
}

function Expect-Refresh {
    param([string]$Label, [hashtable]$Overrides, [string]$ExpectedReason)
    Write-TestCache $Overrides
    $reasons = @(Get-TestReasons)
    if (-not ($reasons -like $ExpectedReason)) {
        throw "${Label}: expected '$ExpectedReason', got '$($reasons -join '; ')'"
    }
    Write-Host "PASS: $Label"
}

try {
    New-Item -ItemType Directory -Force $buildPath, $qtDir | Out-Null
    Set-Content -LiteralPath $compiler -Value 'compiler fixture'
    if (@(Get-TestReasons).Count -ne 0) { throw 'New build requested a reset.' }
    Write-Host 'PASS: new build needs no reset'

    Write-TestCache
    if (@(Get-TestReasons).Count -ne 0) { throw 'Unchanged environment requested a reset.' }
    Write-Host 'PASS: unchanged environment, optional NOTFOUND and install destination preserve cache'

    Write-TestCache @{ Qt6_DIR = $qtDir.Replace('\', '/').ToUpperInvariant() }
    if (@(Get-TestReasons).Count -ne 0) { throw 'Equivalent Windows paths requested a reset.' }
    Write-Host 'PASS: slash and case differences preserve cache'

    Expect-Refresh 'Qt change' @{ Qt6_DIR = (Join-Path $testRoot 'old-qt') } 'Qt installation changed*'
    Expect-Refresh 'compiler change' @{ CMAKE_CXX_COMPILER = (Join-Path $testRoot 'old-cl.exe') } 'CMAKE_CXX_COMPILER changed*'
    Expect-Refresh 'generator change' @{ CMAKE_GENERATOR = 'Visual Studio 17 2022' } 'CMake generator changed*'
    Expect-Refresh 'removed linker' @{ CMAKE_LINKER = (Join-Path $testRoot 'missing-link.exe') } 'CMAKE_LINKER no longer exists*'
    Expect-Refresh 'removed Vulkan SDK' @{ Vulkan_INCLUDE_DIR = (Join-Path $testRoot 'missing-vulkan') } 'Vulkan_INCLUDE_DIR no longer exists*'
    Expect-Refresh 'removed Qt package' @{ Qt6Widgets_DIR = (Join-Path $testRoot 'missing-widgets') } 'Qt6Widgets_DIR no longer exists*'
    Expect-Refresh 'incomplete Qt discovery' @{ Qt6_DIR = 'Qt6_DIR-NOTFOUND' } 'Qt installation changed*'

    Write-TestCache @{ CMAKE_HOME_DIRECTORY = $testRoot }
    $rejected = $false
    try { Get-TestReasons } catch {
        if ($_.Exception.Message -notlike '*different source tree*') { throw }
        $rejected = $true
    }
    if (-not $rejected) { throw 'Foreign source tree was accepted.' }
    Write-Host 'PASS: foreign source tree is rejected'

    Write-TestCache
    $cmakeFiles = Join-Path $buildPath 'CMakeFiles'
    New-Item -ItemType Directory $cmakeFiles | Out-Null
    Set-Content -LiteralPath (Join-Path $cmakeFiles 'stale.txt') -Value 'stale configuration'
    foreach ($name in @('mdv.exe', 'user.txt')) {
        Set-Content -LiteralPath (Join-Path $buildPath $name) -Value 'retain'
    }
    Reset-BuildCache -BuildPath $buildPath -SourcePath $repoRoot
    if ((Test-Path -LiteralPath $cachePath) -or (Test-Path -LiteralPath $cmakeFiles)) {
        throw 'CMake configuration was not reset.'
    }
    foreach ($name in @('mdv.exe', 'user.txt')) {
        if ((Get-Content -LiteralPath (Join-Path $buildPath $name) -Raw).Trim() -ne 'retain') {
            throw "Reset changed $name."
        }
    }
    Write-Host 'PASS: reset removes only CMake cache and generated configuration'

    $rejected = $false
    try { Reset-BuildCache -BuildPath $repoRoot -SourcePath $repoRoot } catch {
        if ($_.Exception.Message -notlike '*in-source build*') { throw }
        $rejected = $true
    }
    if (-not $rejected) { throw 'In-source reset was accepted.' }
    Write-Host 'PASS: in-source reset is rejected'
} finally {
    $resolvedTestRoot = [System.IO.Path]::GetFullPath($testRoot)
    $allowedRoot = [System.IO.Path]::GetFullPath((Join-Path $repoRoot 'build-windows-script-tests')) + [System.IO.Path]::DirectorySeparatorChar
    if (-not $resolvedTestRoot.StartsWith($allowedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Unexpected test directory: $resolvedTestRoot"
    }
    if (Test-Path -LiteralPath $resolvedTestRoot) {
        Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
    }
}
