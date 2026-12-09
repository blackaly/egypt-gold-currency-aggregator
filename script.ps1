<#
.SYNOPSIS
Retrieve the FULL TLS 1.2 certificate chain presented by a website and write it
into a password-protected JKS truststore.

.DESCRIPTION
Built for restricted corporate Windows laptops:
  * Retrieval uses ONLY the built-in .NET Framework (Windows PowerShell 5.1) -
    no modules, no downloads, no NuGet.
  * The only external dependency is keytool.exe, which ships with ANY JRE/JDK
    (browsers and many corporate apps install one).
  * No admin rights required: temp files live under %TEMP% and are deleted on
    exit; the JKS is written to the current directory.
  * Only outbound TCP to the target port is used.
  * If a corporate TLS-intercepting proxy sits in the path, you capture the
    chain your machine actually sees (the corporate one), not the origin site's.

  NOTE: JKS is a legacy Java keystore format. If you control the consumer app
  and don't strictly need JKS, switch -storetype to PKCS12 (Java's modern
  default) - everything else stays the same.

.EXAMPLE
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\make-truststore.ps1

.EXAMPLE
  .\make-truststore.ps1 -Url https://bank.example.com -OutFile bank.jks
#>

[CmdletBinding()]
param(
    [string]$Url,      # e.g. https://bank.example.com  (prompted when omitted)
    [string]$OutFile,  # JKS path (default: <host>.jks in the current directory)
    [int]$Port = 0     # override TCP port (0 = take it from the URL, else 443)
)

$ErrorActionPreference = 'Stop'

function Die([string]$Message) {
    Write-Error $Message
    exit 1
}

function Note([string]$Message) {
    Write-Host $Message
}

function Convert-SecureToString([securestring]$Secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToGlobalAllocUnicode($Secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringUni($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeGlobalAllocUnicode($bstr)
    }
}

function Read-Password() {
    while ($true) {
        $plain = Convert-SecureToString (Read-Host 'JKS truststore password (min 6 chars)' -AsSecureString)
        if ($plain.Length -lt 6) {
            Note 'Password must be at least 6 characters (JKS requirement).'
            continue
        }
        $confirm = Convert-SecureToString (Read-Host 'Confirm password' -AsSecureString)
        if ($plain -ne $confirm) {
            Note 'Passwords do not match.'
            continue
        }
        return $plain
    }
}

# ------------------------------------------------------------- 1. inputs
if (-not $Url) {
    $Url = Read-Host 'Website URL (e.g. https://bank.example.com)'
}
if (-not $Url) { Die 'no URL provided' }
if ($Url -notmatch '^[A-Za-z][A-Za-z0-9+.\-]*://') { $Url = "https://$Url" }

try { $uri = [uri]$Url } catch { Die "cannot parse URL: $Url" }

$targetHost = $uri.Host
if (-not $targetHost) { Die "cannot parse a hostname from: $Url" }

if ($Port -gt 0) { $port = $Port }
elseif ($uri.Port -gt 0) { $port = $uri.Port }
else { $port = 443 }

if (-not $OutFile) { $OutFile = Join-Path (Get-Location) "$targetHost.jks" }

$pass = Read-Password

# --------------------------------------- 2. retrieve the TLS 1.2 chain
# Force TLS 1.2 for the .NET Framework client stack. On modern Windows this is
# enabled by default; this makes the requirement explicit.
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {
    Note 'WARNING: could not force TLS 1.2 via ServicePointManager; relying on OS defaults.'
}

# The validation callback accepts everything but stashes the chain the server
# actually presented. It runs in a fresh runspace, so it must write to $global:.
$global:__TlsChain = $null
$callback = [Net.Security.RemoteCertificateValidationCallback]{
    param($sender, $certificate, $chain, $errors)
    $global:__TlsChain = $chain
    return $true
}

Note "Connecting to ${targetHost}:${port} (forcing TLS 1.2)..."

$tcp = New-Object Net.Sockets.TcpClient
try {
    $tcp.Connect($targetHost, $port)
} catch {
    $tcp.Dispose()
    Die "TCP connect to ${targetHost}:${port} failed: $($_.Exception.GetBaseException().Message)"
}

$ssl = $null
try {
    $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $callback)
    $ssl.AuthenticateAsClient($targetHost, $null, [Net.SecurityProtocolType]::Tls12, $false)
} catch {
    if ($ssl) { $ssl.Dispose() }
    $tcp.Dispose()
    Die "TLS 1.2 handshake with ${targetHost}:${port} failed: $($_.Exception.GetBaseException().Message)"
}

$negotiated = $ssl.SslProtocol
$certs = @()
if ($global:__TlsChain) {
    $certs = @($global:__TlsChain.ChainElements | ForEach-Object { $_.Certificate })
}
if ($certs.Count -eq 0 -and $ssl.RemoteCertificate) {
    $certs = @($ssl.RemoteCertificate)
}
$ssl.Dispose()
$tcp.Dispose()

if ($certs.Count -eq 0) { Die 'server presented no certificates' }

Note ("Negotiated protocol: {0}; certificates presented: {1}" -f $negotiated, $certs.Count)
if ($certs.Count -eq 1) {
    Note 'WARNING: server sent only 1 certificate (no intermediate chain).'
}

# --------------------------------------------------- 3. summarize the chain
Note ''
Note "Certificate chain presented by ${targetHost}:"
for ($i = 0; $i -lt $certs.Count; $i++) {
    $c = $certs[$i]
    Note ("--- chain-{0:D2} ---" -f $i)
    Note ("  Subject : {0}" -f $c.Subject)
    Note ("  Issuer  : {0}" -f $c.Issuer)
    Note ("  Valid   : {0} .. {1}" -f $c.NotBefore, $c.NotAfter)
    Note ("  Serial  : {0}" -f (($c.GetSerialNumber() | ForEach-Object { $_.ToString('X2') }) -join ''))
    # Explicit [byte[]] cast: without it, some PowerShell hosts fail to pick an
    # overload of SHA256.ComputeHash ("Multiple ambiguous overloads found").
    try {
        $sha256 = [Security.Cryptography.SHA256]::Create().ComputeHash([byte[]]$c.RawData)
        Note ("  SHA256  : {0}" -f (($sha256 | ForEach-Object { $_.ToString('X2') }) -join ':'))
    } catch {
        Note '  SHA256  : (could not compute)'
    }
}

# ------------------------------------- 4. write PEM files + password file
$tmp = Join-Path $env:TEMP ("jks-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null

try {
    for ($i = 0; $i -lt $certs.Count; $i++) {
        $b64 = [Convert]::ToBase64String($certs[$i].RawData)
        $lines = New-Object System.Collections.Generic.List[string]
        for ($o = 0; $o -lt $b64.Length; $o += 64) {
            $lines.Add($b64.Substring($o, [Math]::Min(64, $b64.Length - $o)))
        }
        $pem = "-----BEGIN CERTIFICATE-----`r`n" + ($lines -join "`r`n") + "`r`n-----END CERTIFICATE-----`r`n"
        [IO.File]::WriteAllText((Join-Path $tmp ("chain-{0:D2}.pem" -f $i)), $pem)
    }

    # -------------------------------------------------- 5. locate keytool
    $keytool = $null
    $cmd = Get-Command keytool.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $keytool = $cmd.Source }
    elseif ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\keytool.exe'))) {
        $keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
    }
    if (-not $keytool) {
        Die @'
keytool.exe not found. A JRE/JDK is required to create the JKS.
Install any JRE/JDK (or ask IT - most corporate images already have one), or
point JAVA_HOME at an existing installation, then re-run.
'@
    }
    Note "Using keytool: $keytool"

    # ------------------------------------------------ 6. build the JKS
    Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue

    # The password travels to keytool via an environment variable
    # (-storepass:env), never as a command-line argument, so it does not show
    # up in the process list (Task Manager / Get-Process). Verified syntax on
    # OpenJDK and Oracle keytool builds.
    $env:JKS_TRUSTSTORE_PASS = ***
    try {
        for ($i = 0; $i -lt $certs.Count; $i++) {
            $alias = 'chain-{0:D2}' -f $i
            $pemFile = Join-Path $tmp ("chain-{0:D2}.pem" -f $i)
            & $keytool importcert -noprompt -trustcacerts `
                -keystore $OutFile -storetype JKS `
                -storepass:env JKS_TRUSTSTORE_PASS `
                -alias $alias -file $pemFile
            if ($LASTEXITCODE -ne 0) { Die "keytool failed importing certificate $i" }
        }

        # ------------------------------------------------------- 7. verify
        Note ''
        Note "Verifying keystore $OutFile :"
        $listOut = & $keytool -list -v -keystore $OutFile -storetype JKS -storepass:env JKS_TRUSTSTORE_PASS 2>&1
        if ($LASTEXITCODE -ne 0) { Die "keytool verification failed: $listOut" }
        $listOut | Select-String -Pattern 'Alias name|Owner:|Issuer:|Valid from' |
            ForEach-Object { Note ("  " + $_.Line.Trim()) }

        $entryCount = (& $keytool -list -keystore $OutFile -storetype JKS -storepass:env JKS_TRUSTSTORE_PASS 2>$null |
            Select-String -Pattern 'chain-').Count
        if ($entryCount -ne $certs.Count) {
            Die "keystore verification failed: expected $($certs.Count) entries, found $entryCount"
        }

        Note ''
        Note "OK: wrote $($certs.Count) certificate(s) to $OutFile (JKS, password protected)."
        Note 'Use it with:  -Djavax.net.ssl.trustStore={0} -Djavax.net.ssl.trustStorePassword=***' -f $OutFile
    }
    finally {
        Remove-Item Env:JKS_TRUSTSTORE_PASS -ErrorAction SilentlyContinue
    }
}
finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
