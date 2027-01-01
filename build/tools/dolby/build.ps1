param(
    # llvm-mingw's compiler for 64-bit Windows (https://github.com/mstorsjo/llvm-mingw).
    [string]$ClangXX = 'x86_64-w64-mingw32-clang++',
    [string]$Out = ''
)
# Builds mpg-dolby.dll (Dolby Vision through Windows' own Dolby Vision
# Extensions, for mpv's dolbyvision filter) into -Out, by default dist\dolby,
# with libdovi (MIT) from its own release beside it. Dolby's extension itself
# is never part of it: the user has it from the Microsoft Store.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (-not $Out) { $Out = Join-Path $PSScriptRoot '..\..\..\dist\dolby' }
$Url = 'https://github.com/quietvoid/dovi_tool/releases/download/2.3.5/libdovi-3.5.0-x86_64-pc-windows-msvc.zip'
$Sha = 'f8b98059b253e19e597c3377026b7205695dda1fd015e48baf874dcb92e9dea1'
$Tmp = Join-Path $Out 'tmp'
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null
$Zip = Join-Path $Tmp 'libdovi.zip'
if (-not (Test-Path -LiteralPath $Zip)) {
    curl.exe -fsSL --retry 5 $Url -o $Zip
    if ($LASTEXITCODE -ne 0) { throw "download failed: $Url" }
}
if ((Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash -ne $Sha) { throw "wrong SHA-256: $Zip" }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Zip).Path)
try {
    $e = $z.Entries | Where-Object { $_.Name -eq 'dovi.dll' } | Select-Object -First 1
    [IO.Compression.ZipFileExtensions]::ExtractToFile($e, [IO.Path]::GetFullPath("$Out\dovi.dll"), $true)
} finally { $z.Dispose() }
# The shader as a string in the program (in parts: a literal has a limit).
$h = [IO.File]::ReadAllText("$PSScriptRoot\composer.hlsl").Replace("`r`n", "`n")
$parts = for ($i = 0; $i -lt $h.Length; $i += 8000) { 'R"HLSL(' + $h.Substring($i, [Math]::Min(8000, $h.Length - $i)) + ')HLSL"' }
[IO.File]::WriteAllText("$Tmp\composer.inc", "static const char kComposer[] =`n" + ($parts -join "`n") + ";`n")
$DllTool = Join-Path (Split-Path (Get-Command $ClangXX).Source) 'x86_64-w64-mingw32-dlltool.exe'
& $DllTool -d "$PSScriptRoot\dovi.def" -l "$Tmp\libdovi.a"
if ($LASTEXITCODE -ne 0) { throw 'dlltool failed' }
& $ClangXX -shared -std=c++20 -O2 -static -s -Wall -Wno-unknown-pragmas -DWIN32_LEAN_AND_MEAN -D_WIN32_WINNT=0x0A00 "-I$Tmp" "$PSScriptRoot\mpg_dolby.cpp" -o "$Out\mpg-dolby.dll" "-L$Tmp" '-Wl,-Bdynamic' -ldovi '-Wl,-Bstatic' -ld3d11 -ldxgi -ld3dcompiler_47 -lmfplat -lmfuuid -lole32 -lruntimeobject -lkernel32 -luser32 -luuid
if ($LASTEXITCODE -ne 0) { throw 'mpg-dolby.dll failed' }
Copy-Item "$PSScriptRoot\LICENSES.txt" $Out
Remove-Item -Recurse -Force $Tmp
Get-ChildItem -LiteralPath $Out -File | Format-Table Name, Length -AutoSize
