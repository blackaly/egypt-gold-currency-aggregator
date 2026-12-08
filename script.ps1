$localPassword = $null
try {
    if ($null -ne $Password -and -not [string]::IsNullOrWhiteSpace($PasswordEnvVar)) {
        throw 'Use either -Password or -PasswordEnvVar, not both.'
    }
    $pin = [WebsiteToJksV1_0_1.Engine]::NormalizePin($ExpectedLeafSha256)
    $interactiveWebsite = [string]::IsNullOrWhiteSpace($Website)
    if ($interactiveWebsite) { $Website = Read-Host 'Website (for example https://example.com)' }
    if ([string]::IsNullOrWhiteSpace($Website)) { throw 'A website hostname or HTTPS URL is required.' }
    $address = $Website.Trim()
    if ($address -notmatch '://') { $address = 'https://' + $address }
    $uri = $null
    if (-not [Uri]::TryCreate($address, [UriKind]::Absolute, [ref]$uri)) { throw 'Invalid website address.' }
    if ($uri.Scheme -ne 'https') { throw 'Only HTTPS is supported. Use https://, not http://.' }
    if ($uri.UserInfo) { throw 'URLs containing usernames or passwords are not accepted.' }
    $targetHost = $uri.DnsSafeHost.ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($targetHost)) { throw 'The website hostname is missing.' }
    [Net.IPAddress]$literal = $null
    if (-not [Net.IPAddress]::TryParse($targetHost, [ref]$literal)) {
        if ($targetHost.Length -gt 253) { throw 'Hostname is too long.' }
        foreach ($label in $targetHost.TrimEnd('.').Split('.')) {
            if ($label -notmatch '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$') {
                throw 'Invalid hostname. International domain names must use ASCII/punycode.'
            }
        }
    }
    $port = $uri.Port
    if ($port -lt 1 -or $port -gt 65535) { throw 'Port must be between 1 and 65535.' }
    $defaultOutput = 'truststore-{0}-{1}.jks' -f ($targetHost -replace '[:%]', '_'), $port
    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = $defaultOutput
        if ($interactiveWebsite) {
            $entered = Read-Host ('Output JKS path [{0}]' -f $defaultOutput)
            if (-not [string]::IsNullOrWhiteSpace($entered)) { $OutputPath = $entered }
        }
    }
    if ([IO.Path]::GetExtension($OutputPath) -ine '.jks') { throw 'OutputPath must end in .jks.' }
    $OutputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    [WebsiteToJksV1_0_1.Engine]::CheckOutput($OutputPath, $Force.IsPresent)
    if (-not [string]::IsNullOrWhiteSpace($PemPath)) {
        $PemPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PemPath)
        if ($PemPath -ieq $OutputPath) { throw 'PemPath and OutputPath must be different files.' }
        [WebsiteToJksV1_0_1.Engine]::CheckOutput($PemPath, $Force.IsPresent)
    }
    if ($null -ne $Password) { $localPassword = $Password.Copy() }
    elseif (-not [string]::IsNullOrWhiteSpace($PasswordEnvVar)) {
        $value = [Environment]::GetEnvironmentVariable($PasswordEnvVar, 'Process')
        if ([string]::IsNullOrEmpty($value)) { throw ('Password environment variable "{0}" is missing or empty.' -f $PasswordEnvVar) }
        $localPassword = ConvertTo-SecureString $value -AsPlainText -Force
        $value = $null
        [Environment]::SetEnvironmentVariable($PasswordEnvVar, $null, 'Process')
    }
    else {
        $localPassword = Read-Host 'JKS password (minimum 6 characters; hidden)' -AsSecureString
        $confirmation = Read-Host 'Confirm JKS password' -AsSecureString
        try {
            if (-not [WebsiteToJksV1_0_1.Engine]::PasswordsEqual($localPassword, $confirmation)) { throw 'Passwords do not match.' }
        } finally { if ($null -ne $confirmation) { $confirmation.Dispose() } }
    }
    if ($localPassword.Length -lt 6) { throw 'The JKS password must contain at least 6 UTF-16 characters.' }
    Write-Host ('Connecting to {0}:{1} ...' -f $targetHost, $port)
    $useTls12 = $PSVersionTable.PSEdition -eq 'Desktop'
    $capture = [WebsiteToJksV1_0_1.Engine]::Fetch($targetHost, $port, $TimeoutSeconds, $AllowInvalidCertificate.IsPresent, $pin, $useTls12)
    if ($capture.ValidationErrors) {
        Write-Warning ('Certificate validation was overridden: {0}. Verify fingerprints independently before using the truststore.' -f $capture.ValidationErrors)
    }
    Write-Host ('TLS: {0}' -f $capture.Protocol)
    if (-not $capture.ValidationErrors) { Write-Host 'Certificate validation: passed (OS trust, hostname, validity).' }
    Write-Host 'Revocation (CRL/OCSP): not checked.'
    for ($i = 0; $i -lt $capture.Certificates.Count; $i++) {
        $cert = $capture.Certificates[$i]
        Write-Host ('[{0}] {1}' -f ($i + 1), $cert.Subject)
        Write-Host ('    Issuer: {0}' -f $cert.Issuer)
        Write-Host ('    Expires (UTC): {0}' -f $cert.ExpiresUtc.ToString('o'))
        Write-Host ('    SHA-256: {0}' -f $cert.Sha256)
    }
    [byte[]]$bytes = [WebsiteToJksV1_0_1.Engine]::EncodeJks($capture, $localPassword)
    [WebsiteToJksV1_0_1.Engine]::WriteAtomic($OutputPath, $bytes, $Force.IsPresent)
    Write-Host ('Created: {0}' -f $OutputPath)
    Write-Host ('JKS trusted-certificate entries: {0}' -f $capture.Certificates.Count)
    if (-not [string]::IsNullOrWhiteSpace($PemPath)) {
        try {
            [WebsiteToJksV1_0_1.Engine]::WriteAtomic($PemPath, [WebsiteToJksV1_0_1.Engine]::EncodePem($capture), $Force.IsPresent)
        } catch { throw ('JKS was created, but PEM export failed: {0}' -f $_.Exception.Message) }
        Write-Host ('PEM bundle: {0}' -f $PemPath)
    }
    Write-Host 'Public certificates only; no private keys. No system trust store was modified.'
    [pscustomobject]@{
        Website = ('https://{0}:{1}' -f $(if ($targetHost.Contains(':')) { '[' + $targetHost + ']' } else { $targetHost }), $port)
        OutputPath = $OutputPath
        CertificateCount = $capture.Certificates.Count
        ValidationOverridden = [bool]$capture.ValidationErrors
        RevocationChecked = $false
        PemPath = $PemPath
    }
}
catch {
    # Throw instead of exiting the caller's PowerShell session. powershell.exe
    # -File returns a nonzero process exit code for this terminating error.
    throw ('WebsiteToJks: {0}' -f $_.Exception.Message)
}
finally {
    if ($null -ne $localPassword) { $localPassword.Dispose() }
}
