try{
Set-ExecutionPolicy RemoteSigned -Force -Confirm:$false;
Set-Executionpolicy -Scope CurrentUser -ExecutionPolicy Unrestricted -Force -Confirm:$false;
}catch{}

#f45873b3-b655-43a6-b217-97c00aa0db58 PowerToys CommandNotFound module

Import-Module -Name Microsoft.WinGet.CommandNotFound
#f45873b3-b655-43a6-b217-97c00aa0db58

$env:PSH_SCRIPTS_PATH = "~\src\psh\scripts"
$env:PATH += ";$env:PSH_SCRIPTS_PATH"

$env:POSH_THEMES_PATH = "~\src\oh-my-posh\themes"
#oh-my-posh init pwsh --config "$env:POSH_THEMES_PATH\paradox.omp.json" | Invoke-Expression
oh-my-posh init pwsh --config "$env:POSH_THEMES_PATH\mu-kushal.omp.json" | Invoke-Expression

Import-Module -Name Terminal-Icons

function Disable-Proxy {
    <#
    .SYNOPSIS
        Disables the system proxy server in Windows.
    .DESCRIPTION
        The function disables the use of a proxy server for the current user,
        removes the saved proxy address, and, if administrator rights are available,
        resets the WinHTTP settings (optional).
    .EXAMPLE
        Disable-Proxy
        Disables the proxy and outputs a message about the result.
    .EXAMPLE
        Disable-Proxy -ResetWinHttp
        Disables the proxy and forcibly resets WinHTTP (requires administrator rights).
    #>  

    [CmdletBinding()]
    param(
        [Parameter()]
        [switch]$ResetWinHttp
    )

    $regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"

    try {
        # Disable proxy
        Set-ItemProperty -Path $regPath -Name ProxyEnable -Value 0 -ErrorAction Stop
        Write-Host "[OK] Proxy disabled (ProxyEnable = 0)."

        # Remove proxy address, if it exists
        #if (Get-ItemProperty -Path $regPath -Name ProxyServer -ErrorAction SilentlyContinue) {
        #    Remove-ItemProperty -Path $regPath -Name ProxyServer -Error
        #    Write-Host "[OK] Proxy address removed from registry."
        #} else {
        #    Write-Host "[INFO] Proxy address was not set."
        #}

        # Reset WinHTTP, if requested
        if ($ResetWinHttp) {
            # Check for administrator rights
            $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
            if ($isAdmin) {
                netsh winhttp reset proxy | Out-Null
                Write-Host "[OK] WinHTTP settings have been reset."
            } else {
                Write-Warning "Insufficient rights to reset WinHTTP. Run PowerShell as administrator or remove the -ResetWinHttp flag."
            }
        }
    } catch {
        Write-Error "Failed to disable proxy: $_"
    }
}

Set-Alias -Name no-proxy -Value Disable-Proxy

function Show-PopupAfterDelayAsyncForms {
    param(
        [int]$DelaySeconds,
        [string]$Message = "Time's up!",
        [string]$Title = "Notification"
    )
    Start-Job -Name "PopupAfterDelay" -ScriptBlock {
        param($sec, $msg, $title)
        Add-Type -AssemblyName System.Windows.Forms
        Start-Sleep -Seconds $sec
        [System.Windows.Forms.MessageBox]::Show($msg, $title)
    } -ArgumentList $DelaySeconds, $Message, $Title | Out-Null
}

Set-Alias -Name popup-after -Value Show-PopupAfterDelayAsyncForms

function Start-MonitorProcessNetwork {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,

        [string]$ArgumentList = "",

        [int]$TimeoutSeconds = 30
    )

    $ignoredAddresses = @('0.0.0.0', '::', '127.0.0.1', '::1')

    $dnsCache = @{}
    $results = [System.Collections.Generic.List[object]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()

    function Resolve-HostName {
        param([string]$IP)

        if (-not $dnsCache.ContainsKey($IP)) {
            $dnsCache[$IP] = try {
                [System.Net.Dns]::GetHostEntry($IP).HostName
            }
            catch {
                $IP
            }
        }

        $dnsCache[$IP]
    }

    $proc = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -PassThru

    Write-Host "Process $($proc.Id) : $FilePath started. Monitoring for $TimeoutSeconds seconds..." -ForegroundColor Cyan

    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds -and -not $proc.HasExited) {

        $connections = @(
            Get-NetTCPConnection -OwningProcess $proc.Id -ErrorAction SilentlyContinue |
                Select-Object @{ Name = 'Protocol'; Expression = { 'TCP' } }, RemoteAddress

            Get-NetUDPEndpoint -OwningProcess $proc.Id -ErrorAction SilentlyContinue |
                Select-Object @{ Name = 'Protocol'; Expression = { 'UDP' } }, RemoteAddress
        )

        foreach ($connection in $connections) {

            $ip = $connection.RemoteAddress

            if ([string]::IsNullOrWhiteSpace($ip) -or $ip -in $ignoredAddresses) {
                continue
            }

            $key = "{0}|{1}" -f $connection.Protocol, $ip

            if (-not $seen.Add($key)) {
                continue
            }

            $results.Add(
                [PSCustomObject]@{
                    Time         = Get-Date -Format 'HH:mm:ss'
                    PID          = $proc.Id
                    RemoteIP     = $ip
                    ResolvedName = Resolve-HostName $ip
                    Protocol     = $connection.Protocol
                }
            )
        }

        Start-Sleep -Seconds 1
    }

    if ($results.Count -eq 0) {
        Write-Host "No external network connections detected during monitoring period." -ForegroundColor Yellow
        return
    }

    $results | Sort-Object Protocol, RemoteIP | Format-Table -AutoSize
}

Set-Alias -Name mpn -Value Start-MonitorProcessNetwork

if (-not (Get-Variable -Name VsDevEnvironmentBaseline -Scope Script -ErrorAction SilentlyContinue)) {
    $script:VsDevEnvironmentBaseline = $null
    $script:VsDevEnvironmentWindowTitle = $null
    $script:VsDevEnvironmentVersion = $null
}

function Get-ProcessEnvironmentSnapshot {
    [OutputType([hashtable])]
    param()

    $result = @{}

    foreach ($variable in Get-ChildItem Env:) {
        $result[$variable.Name] = $variable.Value
    }

    return $result
}

function Set-ProcessEnvironmentSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable] $Environment
    )

    # We remove variables that are missing in the restored environment.
    foreach ($variable in @(Get-ChildItem Env:)) {
        if (-not $Environment.ContainsKey($variable.Name)) {
            [Environment]::SetEnvironmentVariable(
                $variable.Name,
                $null,
                [EnvironmentVariableTarget]::Process
            )
        }
    }

    # We are setting the saved values.
    foreach ($entry in $Environment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable(
            $entry.Key,
            $entry.Value,
            [EnvironmentVariableTarget]::Process
        )
    }
}

function Reset-VsDevEnvironment {
    [CmdletBinding()]
    param(
        [switch] $Quiet
    )

    if ($null -eq $script:VsDevEnvironmentBaseline) {
        if (-not $Quiet) {
            Write-Host 'Visual Studio environment is not active.'
        }

        return
    }

    Set-ProcessEnvironmentSnapshot -Environment $script:VsDevEnvironmentBaseline

    try {
        if ($null -ne $script:VsDevEnvironmentWindowTitle) {
            $Host.UI.RawUI.WindowTitle = $script:VsDevEnvironmentWindowTitle
        }
    } catch {
        # Some terminal hosts do not support changing the title.
    }

    $previousVersion = $script:VsDevEnvironmentVersion

    $script:VsDevEnvironmentBaseline = $null
    $script:VsDevEnvironmentWindowTitle = $null
    $script:VsDevEnvironmentVersion = $null

    if (-not $Quiet) {
        Write-Host "Visual Studio $previousVersion environment has been reset."
    }
}

function Enter-VsDevEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('2022', '2026')]
        [string] $Version = '2022',

        [ValidateSet('x86', 'x64', 'arm', 'arm64')]
        [string] $Arch = 'x64',

        [ValidateSet('x86', 'x64', 'arm64')]
        [string] $HostArch = 'x64',

        [switch] $Prerelease
    )

    # Return the process to the state before the previous activation of Visual Studio.
    Reset-VsDevEnvironment -Quiet

    $script:VsDevEnvironmentBaseline = Get-ProcessEnvironmentSnapshot
    $script:VsDevEnvironmentVersion = $Version

    try {
        $script:VsDevEnvironmentWindowTitle = $Host.UI.RawUI.WindowTitle
    } catch {
        $script:VsDevEnvironmentWindowTitle = $null
    }

    try {
        $versionRange = switch ($Version) {
            '2022' { '[17.0,18.0)' }
            '2026' { '[18.0,19.0)' }
        }

        $programFilesX86 = [Environment]::GetFolderPath(
            [Environment+SpecialFolder]::ProgramFilesX86
        )

        if ([string]::IsNullOrWhiteSpace($programFilesX86)) {
            $programFilesX86 = $env:ProgramFiles
        }

        $vswhere = Join-Path `
            $programFilesX86 `
            'Microsoft Visual Studio\Installer\vswhere.exe'

        if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
            throw "vswhere.exe was not found: $vswhere"
        }

        $vswhereArguments = @(
            '-latest',
            '-products', '*',
            '-version', $versionRange,
            '-requires', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
            '-property', 'installationPath'
        )

        if ($Prerelease) {
            $vswhereArguments += '-prerelease'
        }

        $installationPath = & $vswhere @vswhereArguments |
            Select-Object -First 1

        if ($LASTEXITCODE -ne 0) {
            throw "vswhere.exe failed with exit code $LASTEXITCODE."
        }

        $installationPath = [string] $installationPath

        if ([string]::IsNullOrWhiteSpace($installationPath)) {
            throw "Visual Studio $Version with C++ tools was not found."
        }

        $installationPath = $installationPath.Trim()

        $vsDevCmd = Join-Path `
            $installationPath `
            'Common7\Tools\VsDevCmd.bat'

        if (-not (Test-Path -LiteralPath $vsDevCmd -PathType Leaf)) {
            throw "VsDevCmd.bat was not found: $vsDevCmd"
        }

        # VsDevCmd.bat changes the environment only for its own cmd.exe.
        # After execution, we display its full environment by using the SET command.
        $commandLine = @(
            'call'
            "`"$vsDevCmd`""
            '-no_logo'
            "-arch=$Arch"
            "-host_arch=$HostArch"
            '>nul'
            '&&'
            'set'
        ) -join ' '

        $environmentLines = & $env:ComSpec /d /c $commandLine
        $exitCode = $LASTEXITCODE

        if ($exitCode -ne 0) {
            throw "VsDevCmd.bat failed with exit code $exitCode."
        }

        $newEnvironment = @{}

        foreach ($line in $environmentLines) {
            $line = [string] $line
            $separator = $line.IndexOf('=')

            # Variable values may contain additional characters '='.
            # Therefore, we split only on the first one.
            if ($separator -le 0) {
                continue
            }

            $name = $line.Substring(0, $separator)
            $value = $line.Substring($separator + 1)

            $newEnvironment[$name] = $value
        }

        if (-not $newEnvironment.ContainsKey('PATH')) {
            throw 'VsDevCmd.bat did not return PATH.'
        }

        if (-not $newEnvironment.ContainsKey('VSCMD_VER')) {
            throw 'VsDevCmd.bat did not return VSCMD_VER.'
        }

        Set-ProcessEnvironmentSnapshot -Environment $newEnvironment

        $compiler = Get-Command cl.exe `
            -CommandType Application `
            -ErrorAction SilentlyContinue

        if ($null -eq $compiler) {
            throw 'The environment was initialized, but cl.exe was not found.'
        }

        try {
            $Host.UI.RawUI.WindowTitle = 'VS {0}: {1} -> {2} | {3}' -f `
                $Version,
                $HostArch,
                $Arch,
                $script:VsDevEnvironmentWindowTitle
        } catch {
            # The title is irrelevant.
        }

        Write-Host (
            'Visual Studio {0} environment: {1}, host={2}, target={3}' -f
                $Version,
                $env:VSCMD_VER,
                $HostArch,
                $Arch
        )

        Write-Host "Installation: $installationPath"
        Write-Host "cl.exe: $($compiler.Source)"
    } catch {
        Reset-VsDevEnvironment -Quiet
        throw
    }
}

# pwsh.exe -NoLogo -NoExit -Command "& { Enter-VsDevEnvironment 2026 }"

function Add-ProcessPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $resolvedPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
    $resolvedPath = $resolvedPath.TrimEnd('\')

    $entries = @(
        $env:PATH -split ';' |
            Where-Object {
                -not [string]::IsNullOrWhiteSpace($_) -and
                -not [string]::Equals(
                    $_.TrimEnd('\'),
                    $resolvedPath,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
    )

    $env:PATH = (@($resolvedPath) + $entries) -join ';'
}

function Set-JavaEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $JavaHome
    )

    $JavaHome = (Resolve-Path -LiteralPath $JavaHome -ErrorAction Stop).Path

    $java = Join-Path $JavaHome 'bin\java.exe'

    if (-not (Test-Path -LiteralPath $java -PathType Leaf)) {
        throw "java.exe was not found: $java"
    }

    $env:JAVA_HOME = $JavaHome

    Add-ProcessPath -Path (Join-Path $JavaHome 'bin')

    $javaCommand = Get-Command java.exe `
        -CommandType Application `
        -ErrorAction Stop

    Write-Host "JAVA_HOME: $env:JAVA_HOME"
    Write-Host "java.exe: $($javaCommand.Source)"
}

function Set-GraalEnvironment {
    [CmdletBinding()]
    param(
        # [string] $GraalHome = 'C:\jdk\graalvm-community-25.2.4+7.1'
        [string] $GraalHome = 'C:\jdk\graalvm-25.2.4+7.1'
    )

    Set-JavaEnvironment -JavaHome $GraalHome

    $nativeImage = Get-Command native-image.cmd `
        -CommandType Application `
        -ErrorAction SilentlyContinue

    if ($null -eq $nativeImage) {
        throw "native-image.cmd was not found in GraalVM: $GraalHome"
    }

    Write-Host "native-image: $($nativeImage.Source)"
}

function Enter-GraalDevEnvironment {
    [CmdletBinding()]
    param(
        [ValidateSet('2022', '2026')]
        [string] $VisualStudio = '2026',

        # [string] $GraalHome = 'C:\jdk\graalvm-25.2.4+7.1',
        [string] $GraalHome = 'C:\jdk\graalvm-community-25.2.4+7.1',

        [ValidateSet('x86', 'x64', 'arm', 'arm64')]
        [string] $Arch = 'x64',

        [ValidateSet('x86', 'x64', 'arm64')]
        [string] $HostArch = 'x64'
    )

    Enter-VsDevEnvironment `
        -Version $VisualStudio `
        -Arch $Arch `
        -HostArch $HostArch

    Set-GraalEnvironment -GraalHome $GraalHome

    Write-Host
    Write-Host 'Development environment is ready.'
    Write-Host

    & java.exe --version
    Write-Host
    & native-image.cmd --version
}

function Reset-DevEnvironment {
    Reset-VsDevEnvironment
}
# irm https://ollama.com/install.ps1 | iex
# https://ollama.com/library/translategemma
# ollama run translategemma:4b
# /bye
# ollama run qwen3:8b
# /bye

function tr-en-local {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, Position = 0)]
        [AllowEmptyString()]
        [string] $Text,

        [string] $Model = 'qwen3:8b'
    )

    begin {
        $lines = [System.Collections.Generic.List[string]]::new()
    }

    process {
        $lines.Add($Text)
    }

    end {
        $source = $lines -join [Environment]::NewLine

		$prompt = switch -Wildcard ($Model) {
		'translategemma*' {
@"
You are a professional Russian (ru) to English (en) translator.

Translate Russian natural-language text into natural English.
The input may contain source code, scripts, configuration, or documentation.

When source code is present:
- translate only Russian natural-language text, including comments and documentation;
- leave existing English text unchanged;
- preserve source code, identifiers, whitespace, indentation, line breaks, punctuation, quotes, and comment delimiters;
- do not reformat, rewrite, fix, or otherwise modify the code.

Return only the translated input, without explanations or Markdown code fences.

Please translate the following Russian text into English:


$source
"@
		}

		'qwen*' {
@"
Translate all Russian or Cyrillic natural-language text into natural English.

The input may contain source code, scripts, configuration files, documentation,
plain text, mixed Russian and English text, slang, or English words written
phonetically using Cyrillic characters.

Preserve the structure and syntax of the input.

RULES:
- Translate Russian and other natural-language text written in Cyrillic.
- Translate Russian text inside comments.
- Translate Russian text inside string literals.
- Translate Russian documentation and configuration values.
- Leave existing English natural-language text unchanged.
- Preserve programming-language syntax exactly.
- Preserve identifiers, keywords, operators, commands, variable names, paths, URLs,
  punctuation, quotes, backticks, comment delimiters, whitespace, indentation,
  and line breaks.
- Do not change the comment style.
- Do not reformat, fix, normalize, or rewrite code.
- Return only the translated input.
- Do not add explanations or Markdown code fences.

Examples:

Input:
        } catch {
            # Заголовок несущественен.
        }

Output:
        } catch {
            # The title is irrelevant.
        }

Input:
foo("Не удалось открыть файл: " + path)

Output:
foo("Failed to open file: " + path)

Input:
Ю хэв 1 жопа

Output:
You have 1 ass.

Input to translate:


$source
"@
		}

		default {
                throw "No prompt configured for model '$Model'"
            }
		}

        $body = @{
            model      = $Model
            prompt     = $prompt
            stream     = $false
            keep_alive = -1

            options = @{
                num_ctx     = 2048
                temperature = 0
                seed        = 42
            }
        }

        if ($Model -like 'qwen3*') {
            $body.think = $false
        }

        $body = $body | ConvertTo-Json -Depth 3

        try {
            $response = Invoke-RestMethod `
                -Method Post `
                -Uri 'http://localhost:11434/api/generate' `
                -ContentType 'application/json; charset=utf-8' `
                -Body $body `
                -ErrorAction Stop `
                -Verbose:$false
        }
        catch {
            throw "Ollama request failed for model '$Model': $($_.Exception.Message)"
        }
            

        Write-Verbose (
            "Total={0:N1} ms; Load={1:N1} ms; PromptEval={2:N1} ms; Eval={3:N1} ms; OutputTokens={4}; ThinkingChars={5}" -f
                ($response.total_duration / 1e6),
                ($response.load_duration / 1e6),
                ($response.prompt_eval_duration / 1e6),
                ($response.eval_duration / 1e6),
                $response.eval_count,
                $(if ($null -ne $response.thinking) { $response.thinking.Length } else { 0 })
        )

        $result = $response.response
		
		# if ($Model -like 'qwen3*' -and -not $source.Contains('/no_think')) {
		#	$result = $result -replace ' ?/no_think(?=\r?\n?$)', ''
		# }		

        # Remove an enclosing Markdown fence accidentally added by the model.
        if ($result -match '(?s)\A```[^\r\n]*\r?\n(?<body>.*)\r?\n```\s*\z') {
            $result = $Matches.body
        }

        $result
    }
}

function tr-clip {
    Get-Clipboard -Raw | tr-en-local | Set-Clipboard
}

function tre-clip {
    Get-Clipboard -Raw |
        tr-en-local |
        Set-Clipboard
}

function tre {
    $result = Get-Clipboard -Raw | tr-en-local
    $result | Set-Clipboard
    $result
}

function tr-en-test {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowEmptyString()]
        [string] $Text
    )

    begin {
        $lines = [System.Collections.Generic.List[string]]::new()
    }

    process {
        $lines.Add($Text)
    }

    end {
        $source = $lines -join [Environment]::NewLine

        $models = @(
            'translategemma:4b'
            'qwen3:8b'
        )

        foreach ($model in $models) {
            Write-Host ""
            Write-Host "===== $model ====="
            Write-Host ""

            $source | tr-en-local -Model $model -Verbose
        }
    }
}

function tre-test {
    Get-Clipboard -Raw | tr-en-test
}
