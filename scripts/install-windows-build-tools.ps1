$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Fixed-version bootstrapper from the Visual Studio 2026 release history.
$version = '18.13.12503.80'
$versionRange = '[18.13.12503.80,18.13.12503.81)'
$sha256 = 'ef7d69668e9311cc48c2e53cc945bfef00a257a2d496d512adb000be9ba2d327'
$download = "https://download.visualstudio.microsoft.com/download/pr/a8fa9394-7596-49c5-908a-a6fb08c46678/$sha256/vs_BuildTools.exe"
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$installPath = Join-Path $env:ProgramFiles 'Microsoft Visual Studio\18\BuildTools'

$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$compilerComponents = switch ($cpu.Architecture) {
    9 { 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' }
    12 {
        'Microsoft.VisualStudio.Component.VC.Tools.ARM64'
        # The ARM64 compiler component does not include the vcvars extension.
        'Microsoft.VisualStudio.Component.VC.CoreBuildTools'
    }
    default { throw 'A Windows x64 or ARM64 host is required.' }
}
$components = @($compilerComponents) + @('Microsoft.VisualStudio.Component.Windows11SDK.26100', 'Microsoft.VisualStudio.Component.VC.Redist.14.Latest')

function Find-BuildTools {
    if (Test-Path -LiteralPath $vswhere) {
        & $vswhere -latest -products Microsoft.VisualStudio.Product.BuildTools -version $versionRange `
            -requires $components -property installationPath
        if ($LASTEXITCODE -ne 0) { throw "vswhere failed with exit code $LASTEXITCODE." }
    }
}

$instance = Find-BuildTools
if (!$instance) {
    if (Test-Path -LiteralPath $installPath) {
        throw "The Build Tools path $installPath already contains a different or incomplete installation."
    }
    $bootstrapper = Join-Path $env:TEMP "aosstudio-vs-build-tools-$version.exe"
    Invoke-WebRequest -UseBasicParsing -Uri $download -OutFile $bootstrapper
    if ((Get-FileHash -LiteralPath $bootstrapper -Algorithm SHA256).Hash -ne $sha256) {
        throw 'Build Tools bootstrapper SHA-256 mismatch.'
    }
    $arguments = @('--installPath', ('"' + $installPath + '"'), '--addProductLang', 'en-US', '--quiet', '--wait', '--norestart', '--nocache')
    foreach ($component in $components) { $arguments += @('--add', $component) }
    Write-Host "Installing Visual Studio Build Tools $version."
    $process = Start-Process -FilePath $bootstrapper -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -notin @(0, 3010)) { throw "Build Tools installer exited with code $($process.ExitCode)." }
    $instance = Find-BuildTools
    if (!$instance) { throw "Visual Studio Build Tools $version is not ready after installation (installer exit $($process.ExitCode))." }
}

Join-Path $instance 'Common7\Tools'
