# Run after dotnet build -c Release. Only the two pinned, redistributable
# archives and the app-local x86 CRT accompany the standalone executable.
param([string]$Crt)
$ErrorActionPreference = 'Stop'
$out = Join-Path $PSScriptRoot 'bin/Release/net48'
$exe = Join-Path $out 'RayTogether.exe'
$version = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
$manifest = Join-Path $PSScriptRoot 'recomplauncher.json'
$schema = 'https://raw.githubusercontent.com/elripalda/RecompLauncher/39e0b4fd68296cee0b7ff27b816951c43bff386c/docs/recomplauncher.schema.json'
$json = Get-Content -Raw -LiteralPath $manifest
if (!(Test-Json -Json $json -Schema (Invoke-WebRequest $schema).Content)) { throw 'Invalid RecompLauncher manifest.' }
$spec = $json | ConvertFrom-Json
if ($spec.repo -cne 'GianniGr/RayTogether-Launcher' -or
    $spec.start.program[0] -cne 'RayTogether.exe' -or $spec.prepare.program[0] -cne 'RayTogether.exe') {
    throw 'Manifest does not describe this release.'
}
if (!$Crt) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    $Crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x86\Microsoft.VC*.CRT" -Directory |
        Sort-Object { [version]$_.Parent.Parent.Name } -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$Crt) { throw 'Provide -Crt pointing at the Visual Studio redistributable x86 CRT folder.' }
$stage = Join-Path $out ('package-' + [guid]::NewGuid().ToString('N'))
$cache = Join-Path $out 'downloads'
function Include-Archive($url, $hash) {
    $name = [IO.Path]::GetFileName($url)
    $dest = Join-Path $cache $name
    if (!(Test-Path $dest) -or (Get-FileHash $dest).Hash -ne $hash) {
        Invoke-WebRequest $url -OutFile $dest
    }
    if ((Get-FileHash $dest).Hash -ne $hash) { throw "Digest mismatch for $name" }
    Copy-Item $dest "$stage/payload/"
}
try {
    New-Item -ItemType Directory -Force -Path "$stage/payload/x86", $cache | Out-Null
    Copy-Item $exe, $manifest $stage
    Include-Archive 'https://github.com/GianniGr/rayman2-online/releases/download/v0.3.0/OpenSpace-Coop-4P-dc57d842cbaf.zip' '47401b4d193871e1882fdcba1dd5ab67726381594019caddec5aee5bb6a214ba'
    Include-Archive 'https://www.python.org/ftp/python/3.13.12/python-3.13.12-embed-amd64.zip' '76f238f606250c87c6beac75dccd35ee99070a13490555936abb6cb64ecce3d0'
    foreach ($dll in 'msvcp140.dll','vcruntime140.dll') {
        $file = Join-Path $Crt $dll
        $sign = Get-AuthenticodeSignature $file
        $publishers = 'Microsoft Corporation','Microsoft Windows Software Compatibility Publisher'
        if ($sign.Status -ne 'Valid' -or $sign.SignerCertificate.GetNameInfo('SimpleName',$false) -notin $publishers -or
            [Diagnostics.FileVersionInfo]::GetVersionInfo($file).CompanyName -ne 'Microsoft Corporation') {
            throw "Check the redistributable: $dll"
        }
        Copy-Item $file "$stage/payload/x86/"
    }
    $zip = Join-Path $out "RayTogether-v$version-Windows-x64.zip"
    $tmp = "$stage.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $tmp)
    Move-Item $tmp $zip -Force
    Get-FileHash $exe,$manifest,$zip | Format-List Path,Hash
} finally {
    if (Test-Path $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
