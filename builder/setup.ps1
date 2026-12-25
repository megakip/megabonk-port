# Gets a private copy of Python into tools\ (nothing is installed on the PC) and starts build.py.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root 'tools'
$py = Join-Path $tools 'python\tools\python.exe'
$ok = Join-Path $tools 'python\ready.txt'
$url = 'https://api.nuget.org/v3-flatcontainer/python/3.11.9/python.3.11.9.nupkg'
$sha = '9283876D58C017E0E846F95B490DA3BCA0FC0A6EE1134B2870677CFB7EEC3C67'
try {
  if ($root.Length -gt 60) { throw "This folder path is too long for Windows: $root`nMove the folder to something short, such as C:\megabonk-port, and start again." }
  $want = (Get-FileHash (Join-Path $PSScriptRoot 'requirements.txt') -Algorithm SHA256).Hash
  if (-not ((Test-Path $ok) -and ((Get-Content $ok -Raw).Trim() -eq $want))) {
    New-Item -ItemType Directory -Force $tools | Out-Null
    if (-not (Test-Path $py)) {
      Write-Host 'Getting Python (17 MB)...'
      $zip = Join-Path $tools 'python.zip'
      Invoke-WebRequest -UseBasicParsing $url -OutFile $zip
      if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $sha) { Remove-Item $zip; throw 'The Python download is damaged. Start again.' }
      Expand-Archive $zip (Join-Path $tools 'python') -Force
      Remove-Item $zip
    }
    Write-Host 'Getting the Python parts (about 100 MB)...'
    & $py -I -m pip install --quiet --disable-pip-version-check --no-warn-script-location -r (Join-Path $PSScriptRoot 'requirements.txt')
    if ($LASTEXITCODE -ne 0) { throw 'Could not get the Python parts. Check the internet connection and start again.' }
    Set-Content $ok $want
  }
  & $py -X utf8 (Join-Path $PSScriptRoot 'build.py') @args
  exit $LASTEXITCODE
} catch {
  Write-Host ''
  Write-Host "STOPPED: $($_.Exception.Message)" -ForegroundColor Red
  exit 1
}
