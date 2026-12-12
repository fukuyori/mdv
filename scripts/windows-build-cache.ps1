function Test-SameBuildPath {
    param([string]$Left, [string]$Right)

    if (-not $Left -or -not $Right) { return $false }
    $leftPath = [System.IO.Path]::GetFullPath($Left).TrimEnd('\', '/')
    $rightPath = [System.IO.Path]::GetFullPath($Right).TrimEnd('\', '/')
    return [string]::Equals($leftPath, $rightPath, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-BuildCacheRefreshReasons {
    param(
        [string]$BuildPath,
        [string]$SourcePath,
        [string]$QtPrefix,
        [string]$Generator,
        [hashtable]$SelectedTools
    )

    $cachePath = Join-Path $BuildPath 'CMakeCache.txt'
    if (-not (Test-Path -LiteralPath $cachePath)) { return }

    $cache = @{}
    foreach ($line in Get-Content -LiteralPath $cachePath) {
        if ($line -match '^([^#/:=][^:=]*):[^=]+=(.*)$') {
            $cache[$Matches[1]] = $Matches[2]
        }
    }
    if ($cache.CMAKE_HOME_DIRECTORY -and -not (Test-SameBuildPath $cache.CMAKE_HOME_DIRECTORY $SourcePath)) {
        throw "The build directory belongs to a different source tree: $($cache.CMAKE_HOME_DIRECTORY)"
    }
    if (-not (Test-SameBuildPath $cache.Qt6_DIR (Join-Path $QtPrefix 'lib\cmake\Qt6'))) {
        'Qt installation changed or Qt discovery was incomplete.'
    }
    if ($Generator -and $cache.CMAKE_GENERATOR -ne $Generator) {
        "CMake generator changed to $Generator."
    }
    foreach ($key in $SelectedTools.Keys) {
        if ($cache.ContainsKey($key) -and -not (Test-SameBuildPath $cache[$key] $SelectedTools[$key])) {
            "$key changed to $($SelectedTools[$key])."
        }
    }

    # Ignore optional NOTFOUND entries and install destinations. Check only
    # discovered tools, Qt packages and Vulkan SDK paths used by this build.
    $toolKeys = @('CMAKE_C_COMPILER', 'CMAKE_CXX_COMPILER', 'CMAKE_LINKER',
        'CMAKE_AR', 'CMAKE_RC_COMPILER', 'CMAKE_MT', 'CMAKE_MAKE_PROGRAM')
    foreach ($key in $cache.Keys) {
        if ($key -notin $toolKeys -and $key -notmatch '^Qt6.*_DIR$|^Vulkan_') { continue }
        $value = $cache[$key]
        if ($value -and -not $value.EndsWith('-NOTFOUND') -and
            [System.IO.Path]::IsPathRooted($value) -and -not (Test-Path -LiteralPath $value)) {
            "$key no longer exists: $value"
        }
    }
}

function Reset-BuildCache {
    param([string]$BuildPath, [string]$SourcePath)

    $buildRoot = [System.IO.Path]::GetFullPath($BuildPath).TrimEnd('\', '/')
    if (Test-SameBuildPath $buildRoot $SourcePath) {
        throw 'Refusing to reset an in-source build. Use the default build directory.'
    }
    # Remove only CMake's cache and generated configuration, retaining the
    # build directory and executables. CMake 3.16 is supported (no --fresh).
    $targets = @('CMakeCache.txt', 'CMakeFiles') | ForEach-Object {
        [System.IO.Path]::GetFullPath((Join-Path $buildRoot $_))
    }
    foreach ($target in $targets) {
        if (-not (Test-SameBuildPath (Split-Path -Parent $target) $buildRoot)) {
            throw "Refusing to reset a path outside the build directory: $target"
        }
        if (Test-Path -LiteralPath $target) {
            $item = Get-Item -LiteralPath $target -Force
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                throw "Refusing to reset a linked CMake path: $target"
            }
        }
    }
    foreach ($target in $targets) {
        if (Test-Path -LiteralPath $target) {
            Remove-Item -LiteralPath $target -Recurse -Force
        }
    }
}
