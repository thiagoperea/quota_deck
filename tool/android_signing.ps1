# Cria a chave de assinatura do APK e cadastra os quatro secrets no GitHub.
# Roda uma vez, na máquina do mantenedor. A senha é digitada aqui e não é
# gravada em arquivo nem passada na linha de comando.
$ErrorActionPreference = 'Stop'
$keystore = Join-Path $HOME 'quotadeck-release.jks'
$alias = 'quotadeck'
$repo = 'thiagoperea/quota_deck'

if (Test-Path $keystore) { throw "$keystore já existe; não vou sobrescrever." }
$keytool = Join-Path $env:ProgramFiles 'Android\Android Studio\jbr\bin\keytool.exe'
if ($env:JAVA_HOME) { $keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe' }
if (-not (Test-Path $keytool)) { throw 'keytool não encontrado; defina JAVA_HOME.' }
gh auth status
if ($LASTEXITCODE -ne 0) { throw 'Faça "gh auth login" antes.' }

function Read-Secret($prompt) {
    $secure = Read-Host $prompt -AsSecureString
    (New-Object System.Net.NetworkCredential('', $secure)).Password
}
$password = Read-Secret 'Senha nova da chave (mínimo 6 caracteres)'
if ($password.Length -lt 6) { throw 'Senha curta.' }
if ($password -cne (Read-Secret 'Repita a senha')) { throw 'As senhas não conferem.' }

$env:QD_KEY_PASSWORD = $password
try {
    & $keytool -genkeypair -keystore $keystore -storetype PKCS12 -alias $alias `
        -keyalg RSA -keysize 4096 -validity 10000 -dname 'CN=QuotaDeck' `
        -storepass:env QD_KEY_PASSWORD -keypass:env QD_KEY_PASSWORD
    if ($LASTEXITCODE -ne 0) { throw 'keytool falhou.' }
} finally {
    Remove-Item Env:QD_KEY_PASSWORD
}

# Por stdin, para os valores não aparecerem na lista de processos.
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
$secrets = [ordered]@{
    ANDROID_KEYSTORE_BASE64   = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
    ANDROID_KEYSTORE_PASSWORD = $password
    ANDROID_KEY_ALIAS         = $alias
    ANDROID_KEY_PASSWORD      = $password
}
foreach ($name in $secrets.Keys) {
    $secrets[$name] | gh secret set $name --repo $repo
    if ($LASTEXITCODE -ne 0) { throw "Falha ao cadastrar $name." }
}
Write-Host "Pronto. Guarde uma cópia de $keystore e da senha fora deste PC."
