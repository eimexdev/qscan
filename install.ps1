# Installs or updates qscan on Windows:
#   irm https://raw.githubusercontent.com/eimexdev/qscan/main/install.ps1 | iex
# QSCAN_BIN picks another folder. QSCAN_FILE installs a qscan built here instead of the latest release.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # An update goes where qscan already is.
    $there = Get-Command qscan.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $bin = if ($env:QSCAN_BIN) { $env:QSCAN_BIN } elseif ($there) { Split-Path $there.Source } else { "$env:LOCALAPPDATA\Programs\qscan" }
    New-Item -ItemType Directory -Force $bin | Out-Null
    $bin = (Resolve-Path $bin).Path
    $new = Join-Path $bin 'qscan.new.exe'
    $to = Join-Path $bin 'qscan.exe'

    try {
        if ($env:QSCAN_FILE) { Copy-Item $env:QSCAN_FILE $new -Force } else {
            Write-Host 'Downloading qscan'
            $from = 'https://github.com/eimexdev/qscan/releases/latest/download'
            Invoke-WebRequest -UseBasicParsing "$from/SHA256SUMS.txt" -OutFile $new
            $line = Get-Content $new | Where-Object { $_ -like '*qscan-windows-x86_64.exe' }
            Invoke-WebRequest -UseBasicParsing "$from/qscan-windows-x86_64.exe" -OutFile $new
            if (-not $line -or (Get-FileHash $new -Algorithm SHA256).Hash -ne "$line".Split(' ')[0]) { throw 'The download arrived damaged. Try again.' }
        }
        # Windows won't replace a program that is running, but it will rename it out of the way.
        Remove-Item "$to.old" -Force -ErrorAction SilentlyContinue
        if (Test-Path $to) { Move-Item $to "$to.old" -Force }
        Move-Item $new $to
        Remove-Item "$to.old" -Force -ErrorAction SilentlyContinue
        if (";$env:Path;" -notlike "*;$bin;*") { $env:Path = "$bin;$env:Path" }

        Write-Host "Installed $(& $to --version) in $bin"
        if (-not $env:QSCAN_BIN) {
            # Read and written unexpanded, so entries like %USERPROFILE%\bin stay as they are.
            $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
            $path = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $all = [Environment]::ExpandEnvironmentVariables($path) + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine')
            if (";$all;" -notlike "*;$bin;*") {
                $key.SetValue('Path', ($path.TrimEnd(';') + ";$bin").TrimStart(';'), [Microsoft.Win32.RegistryValueKind]::ExpandString)
                # Setting any variable tells the rest of Windows to look again.
                [Environment]::SetEnvironmentVariable('QSCAN_INSTALL', $null, 'User')
                Write-Host 'Added it to your PATH. Terminals that are already open need reopening.'
            }
            $key.Close()
        }
        Write-Host 'Next, connect your iPhone: qscan pair'
    } finally { Remove-Item $new -Force -ErrorAction SilentlyContinue }
}
