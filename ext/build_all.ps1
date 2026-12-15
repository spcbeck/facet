param(
    [switch]$Force,
    [string]$VcpkgRoot = $env:VCPKG_ROOT
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ScriptPath = $MyInvocation.MyCommand.Path

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue) -or -not (Get-Command lib.exe -ErrorAction SilentlyContinue)) {
    throw "cl.exe and lib.exe are required on PATH. Run from a Visual Studio x64 Developer Prompt or after ilammy/msvc-dev-cmd."
}

function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Content
    )
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Invoke-Tool {
    param(
        [string]$Exe,
        [string[]]$Arguments
    )
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Exe failed with exit code $LASTEXITCODE"
    }
}

function Test-UpToDate {
    param(
        [string]$Target,
        [string[]]$Inputs
    )
    if (-not (Test-Path $Target)) {
        return $false
    }
    $targetTime = (Get-Item $Target).LastWriteTimeUtc
    foreach ($input in $Inputs) {
        if ((Get-Item $input).LastWriteTimeUtc -gt $targetTime) {
            return $false
        }
    }
    return $true
}

# 1. Build ext/meshoptimizer/meshoptimizer.lib
$MeshoptDir = Join-Path $ScriptDir "meshoptimizer"
Push-Location $MeshoptDir
try {
    $meshoptSrcs = @(
        "allocator.cpp",
        "indexgenerator.cpp",
        "simplifier.cpp",
        "vcacheoptimizer.cpp",
        "overdrawoptimizer.cpp",
        "vfetchoptimizer.cpp",
        "vertexcodec.cpp",
        "indexcodec.cpp",
        "vertexfilter.cpp",
        "quantization.cpp",
        "remesher.cpp",
        "clusterizer.cpp",
        "partition.cpp",
        "meshletutils.cpp",
        "spatialorder.cpp",
        "facet_clusterlod.cpp"
    )
    $meshoptInputs = @($ScriptPath) + (Get-ChildItem -File -Include *.cpp, *.h | ForEach-Object { $_.FullName })
    $meshoptLib = Join-Path $MeshoptDir "meshoptimizer.lib"

    if (-not $Force -and (Test-UpToDate -Target $meshoptLib -Inputs $meshoptInputs)) {
        Write-Host "Up to date: $meshoptLib"
    } else {
        Remove-Item -Force -ErrorAction SilentlyContinue *.obj, meshoptimizer.lib
        $clArgs = @("/O2", "/MT", "/EHsc", "/std:c++17", "/DNOMINMAX", "/DWIN32_LEAN_AND_MEAN", "/D_CRT_SECURE_NO_WARNINGS", "/MP", "/nologo", "/c") + $meshoptSrcs
        Invoke-Tool -Exe "cl.exe" -Arguments $clArgs
        $meshoptObjs = $meshoptSrcs | ForEach-Object { [System.IO.Path]::ChangeExtension($_, ".obj") }
        Invoke-Tool -Exe "lib.exe" -Arguments (@("/nologo", "/OUT:meshoptimizer.lib") + $meshoptObjs)
        Write-Host "Built $meshoptLib"
    }
} finally {
    Pop-Location
}

# 2. Build ext/imgproc/facet_imgproc.lib + ext/imgproc/libwebp.ldflags
$ImgprocDir = Join-Path $ScriptDir "imgproc"
Push-Location $ImgprocDir
try {
    $vcpkgCandidates = @()
    if ($VcpkgRoot) { $vcpkgCandidates += $VcpkgRoot }
    if ($env:VCPKG_INSTALLATION_ROOT) { $vcpkgCandidates += $env:VCPKG_INSTALLATION_ROOT }
    $vcpkgCandidates += "C:\vcpkg"

    $vcpkgStatic = $null
    foreach ($candidate in $vcpkgCandidates) {
        $tripletDir = Join-Path $candidate "installed\x64-windows-static"
        if (Test-Path $tripletDir) {
            $vcpkgStatic = $tripletDir
            break
        }
    }

    $cflags = @()
    $ldflags = @()
    $addedInclude = $false

    if ($vcpkgStatic) {
        $incDir = Join-Path $vcpkgStatic "include"
        $libDir = Join-Path $vcpkgStatic "lib"

        $webpHeader = Join-Path $incDir "webp\decode.h"
        $webpLib = $null
        foreach ($name in @("libwebp.lib", "webp.lib")) {
            $p = Join-Path $libDir $name
            if (Test-Path $p) { $webpLib = $p; break }
        }

        if ((Test-Path $webpHeader) -and $webpLib) {
            $cflags += "/DFACET_HAVE_LIBWEBP"
            $cflags += "/I$incDir"
            $addedInclude = $true
            $ldflags += "`"$($webpLib -replace '\\', '/')`""

            foreach ($name in @("libsharpyuv.lib", "sharpyuv.lib")) {
                $p = Join-Path $libDir $name
                if (Test-Path $p) {
                    $ldflags += "`"$($p -replace '\\', '/')`""
                    break
                }
            }
        }

        $zlibHeader = Join-Path $incDir "zlib.h"
        $zlibLib = $null
        foreach ($name in @("zlib.lib", "z.lib")) {
            $p = Join-Path $libDir $name
            if (Test-Path $p) { $zlibLib = $p; break }
        }

        if ((Test-Path $zlibHeader) -and $zlibLib) {
            $cflags += "/DFACET_HAVE_ZLIB"
            if (-not $addedInclude) {
                $cflags += "/I$incDir"
                $addedInclude = $true
            }
            $ldflags += "`"$($zlibLib -replace '\\', '/')`""
        }
    }

    $combinedLdflags = ($ldflags -join " ").Trim()
    $imgprocLib = Join-Path $ImgprocDir "facet_imgproc.lib"
    $ldflagsFile = Join-Path $ImgprocDir "libwebp.ldflags"
    $imgprocInputs = @($ScriptPath) + (Get-ChildItem -File -Include *.c, *.h | ForEach-Object { $_.FullName })

    $upToDate = $false
    if (-not $Force -and (Test-Path $imgprocLib) -and (Test-Path $ldflagsFile)) {
        $prevLdflags = ([System.IO.File]::ReadAllText($ldflagsFile)).Trim()
        if ($prevLdflags -eq $combinedLdflags -and (Test-UpToDate -Target $imgprocLib -Inputs $imgprocInputs)) {
            $upToDate = $true
        }
    }

    if ($upToDate) {
        Write-Host "Up to date: $imgprocLib"
    } else {
        Remove-Item -Force -ErrorAction SilentlyContinue *.obj, facet_imgproc.lib
        $clArgs = @("/O2", "/MT", "/D_CRT_SECURE_NO_WARNINGS", "/nologo", "/c") + $cflags + @("facet_imgproc.c", "/Fo:facet_imgproc.obj")
        Invoke-Tool -Exe "cl.exe" -Arguments $clArgs
        Invoke-Tool -Exe "lib.exe" -Arguments @("/nologo", "/OUT:facet_imgproc.lib", "facet_imgproc.obj")
        Write-Utf8NoBom -Path $ldflagsFile -Content "$combinedLdflags`n"
        $hasWebp = $cflags -contains "/DFACET_HAVE_LIBWEBP"
        $hasZlib = $cflags -contains "/DFACET_HAVE_ZLIB"
        Write-Host "Built $imgprocLib$(if ($hasWebp) { ' (with libwebp)' })$(if ($hasZlib) { ' (with zlib)' })"
    }
} finally {
    Pop-Location
}

# 3. Build ext/basisu/facet_basisu.lib + ext/basisu/libbasisu.flags
$BasisuDir = Join-Path $ScriptDir "basisu"
Push-Location $BasisuDir
try {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:FACET_BASISU_SSE) {
        $useSse = $env:FACET_BASISU_SSE
    } elseif ($arch -eq "AMD64" -or $arch -eq "x86_64") {
        $useSse = "1"
    } else {
        $useSse = "0"
    }

    $sseFlag = if ($useSse -eq "1") { "/DBASISU_SUPPORT_SSE=1" } else { "/DBASISU_SUPPORT_SSE=0" }
    $basisuLib = Join-Path $BasisuDir "facet_basisu.lib"
    $flagsFile = Join-Path $BasisuDir "libbasisu.flags"
    $basisuInputs = @($ScriptPath) + (Get-ChildItem -Recurse -File -Include *.c, *.cpp, *.h, *.inl, *.inc | ForEach-Object { $_.FullName })

    $upToDate = $false
    if (-not $Force -and (Test-Path $basisuLib) -and (Test-Path $flagsFile)) {
        $prevFlags = ([System.IO.File]::ReadAllText($flagsFile)).Trim()
        if ($prevFlags -eq $sseFlag -and (Test-UpToDate -Target $basisuLib -Inputs $basisuInputs)) {
            $upToDate = $true
        }
    }

    if ($upToDate) {
        Write-Host "Up to date: $basisuLib"
    } else {
        $cppSrcs = @(
            "encoder\basisu_astc_hdr_6x6_enc.cpp",
            "encoder\basisu_astc_hdr_common.cpp",
            "encoder\basisu_astc_ldr_common.cpp",
            "encoder\basisu_astc_ldr_encode.cpp",
            "encoder\basisu_astc_ldr_fencode.cpp",
            "encoder\basisu_backend.cpp",
            "encoder\basisu_basis_file.cpp",
            "encoder\basisu_bc15_spmd.cpp",
            "encoder\basisu_bc15_spmd_sse.cpp",
            "encoder\basisu_bc7e_scalar.cpp",
            "encoder\basisu_bc7enc.cpp",
            "encoder\basisu_comp.cpp",
            "encoder\basisu_dds_export.cpp",
            "encoder\basisu_enc.cpp",
            "encoder\basisu_etc.cpp",
            "encoder\basisu_frontend.cpp",
            "encoder\basisu_gpu_texture.cpp",
            "encoder\basisu_kernels_sse.cpp",
            "encoder\basisu_opencl.cpp",
            "encoder\basisu_pvrtc1_4.cpp",
            "encoder\basisu_resample_filters.cpp",
            "encoder\basisu_resampler.cpp",
            "encoder\basisu_ssim.cpp",
            "encoder\basisu_tinyexr.cpp",
            "encoder\basisu_uastc_enc.cpp",
            "encoder\basisu_uastc_hdr_4x4_enc.cpp",
            "encoder\basisu_xbc7_encode.cpp",
            "encoder\jpgd.cpp",
            "encoder\pvpngreader.cpp",
            "transcoder\basisu_transcoder.cpp",
            "facet_basisu.cpp"
        )

        $objDir = Join-Path $BasisuDir "obj"
        if (Test-Path $objDir) {
            Remove-Item -Force -Recurse $objDir
        }
        New-Item -ItemType Directory -Path $objDir | Out-Null
        Remove-Item -Force -ErrorAction SilentlyContinue zstd\zstd.obj, facet_basisu.lib

        Invoke-Tool -Exe "cl.exe" -Arguments @("/O2", "/MT", "/D_CRT_SECURE_NO_WARNINGS", "/nologo", "/c", "zstd\zstd.c", "/Fo:zstd\zstd.obj")

        $cppArgs = @(
            "/O2", "/MT", "/EHsc", "/std:c++17",
            "/DNOMINMAX", "/DWIN32_LEAN_AND_MEAN", "/D_CRT_SECURE_NO_WARNINGS",
            "/D_LARGEFILE64_SOURCE=1", "/D_FILE_OFFSET_BITS=64",
            $sseFlag,
            "/DBASISU_SUPPORT_ASTCENC=0",
            "/DBASISU_DISABLE_ANDROID_ASTC_DECOMP=1",
            "/DBASISD_SUPPORT_KTX2_ZSTD=1",
            "/I.", "/Iencoder", "/Itranscoder", "/Izstd",
            "/MP", "/nologo", "/c", "/Fo:obj\"
        ) + $cppSrcs
        Invoke-Tool -Exe "cl.exe" -Arguments $cppArgs

        $cppObjs = $cppSrcs | ForEach-Object {
            Join-Path "obj" ([System.IO.Path]::ChangeExtension((Split-Path -Leaf $_), ".obj"))
        }
        Invoke-Tool -Exe "lib.exe" -Arguments (@("/nologo", "/OUT:facet_basisu.lib", "zstd\zstd.obj") + $cppObjs)
        Write-Utf8NoBom -Path $flagsFile -Content "$sseFlag`n"
        Write-Host "Built $basisuLib$(if ($useSse -eq '1') { ' (with SSE4.1)' })"
    }
} finally {
    Pop-Location
}
