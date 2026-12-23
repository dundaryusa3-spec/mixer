param([switch]$Vulkan)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = Split-Path $PSScriptRoot -Parent
$workspace = Join-Path ([IO.Path]::GetTempPath()) ('Mixer-build-' + [Guid]::NewGuid().ToString('N'))
$dest = Join-Path $PSScriptRoot 'engine'

function Get-PinnedTree([string]$name, [string]$sha, [string]$folder) {
    New-Item -Path $folder -Type Directory -Force | Out-Null
    $zip = "$folder.zip"
    curl.exe -fsSL --retry 4 "https://codeload.github.com/ServeurpersoCom/$name/tar.gz/$sha" -o $zip
    tar.exe -xzf $zip --strip-components=1 -C $folder
    if (!(Test-Path "$folder/CMakeLists.txt")) {throw "Unable to extract $name"}
}
try {
    $src = Join-Path $workspace 'ace'
    $obj = Join-Path $workspace 'build'
    Get-PinnedTree 'acestep.cpp' 'dea01b490beb0a58dfd6d4b8d37bfb8392236176' $src
    Get-PinnedTree 'ggml' '9b044a1dabb929ba14444fab3fdff5ddebe067ee' "$src/ggml"
    Copy-Item "$repo/Generate.cpp", "$repo/MorphCurve.hpp", "$PSScriptRoot/renderer.cpp" $src
    # The public iOS header appends CoreAudio declarations after the shared renderer API.
    (Get-Content "$repo/Mixer.h" -Raw).Replace('#include "Kernel/Studio.h"', '') | Set-Content "$src/Mixer.h" -Encoding utf8
    @'

add_executable(mixer-render renderer.cpp)
target_compile_features(mixer-render PRIVATE cxx_std_20)
target_compile_definitions(mixer-render PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(mixer-render PRIVATE acestep-core)
link_ggml_backends(mixer-render)
'@ | Add-Content "$src/CMakeLists.txt" -Encoding utf8
    $gpu = if ($Vulkan) {'ON'} else {'OFF'}
    cmake -S $src -B $obj -A x64 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_BLAS=OFF -DGGML_OPENMP=OFF "-DGGML_VULKAN=$gpu" -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DCMAKE_POLICY_DEFAULT_CMP0091=NEW
    cmake --build $obj --config Release --target mixer-render --parallel
    New-Item -Path $dest -Type Directory -Force | Out-Null
    Copy-Item "$obj/Release/mixer-render.exe" $dest
    Get-ChildItem "$obj/Release/" -Filter '*.dll' | Copy-Item -Destination $dest
    Copy-Item "$repo/models.json" $dest
    Copy-Item "$src/LICENSE" "$dest/ACE-LICENSE.txt"
    Copy-Item "$src/ggml/LICENSE" "$dest/GGML-LICENSE.txt"
    Copy-Item "$src/vendor/yyjson/LICENSE*" "$dest/" -ErrorAction SilentlyContinue
    & "$dest/mixer-render.exe" --test
    if ($LASTEXITCODE -ne 0) {throw 'Mixer Windows renderer smoke test failed'}
} finally {
    if (Test-Path $workspace) {Remove-Item $workspace -Recurse -Force}
}
