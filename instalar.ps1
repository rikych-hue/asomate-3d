# Descarga e instala todo dentro de esta carpeta. No modifica el sistema.
# Uso: powershell -ExecutionPolicy Bypass -File instalar.ps1
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$raiz = $PSScriptRoot

function Get-Verificado($url, $destino, $hash, $algoritmo) {
    if ((Test-Path -LiteralPath $destino) -and (Get-FileHash -LiteralPath $destino -Algorithm $algoritmo).Hash -eq $hash) { return }
    Write-Host "Descargando $(Split-Path $destino -Leaf)..."
    Invoke-WebRequest $url -OutFile $destino -UseBasicParsing
    if ((Get-FileHash -LiteralPath $destino -Algorithm $algoritmo).Hash -ne $hash) {
        Remove-Item -LiteralPath $destino
        throw "La descarga de $url no coincide con la huella esperada."
    }
}

if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    throw 'Falta Python 3.12: winget install Python.Python.3.12'
}
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    Write-Warning 'Falta FFmpeg; el video no tendra sonido. Instalalo con: winget install Gyan.FFmpeg'
}

$venv = Join-Path $raiz 'motor\venv'
$py = Join-Path $venv 'Scripts\python.exe'
if (-not (Test-Path -LiteralPath $py)) {
    Write-Host 'Creando entorno de Python...'
    python -m venv $venv
    if ($LASTEXITCODE) { throw 'No se pudo crear el entorno de Python.' }
}
Write-Host 'Instalando librerias...'
& $py -m pip install -q --disable-pip-version-check -r (Join-Path $raiz 'motor\requirements.txt')
if ($LASTEXITCODE) { throw 'Fallo la instalacion de librerias.' }
# ONNX Runtime necesita estas DLL y no todos los Windows las traen.
foreach ($dll in 'msvcp140', 'msvcp140_1', 'vcruntime140', 'vcruntime140_1') {
    Copy-Item -LiteralPath "$venv\Scripts\$dll.dll" "$venv\Lib\site-packages\onnxruntime\capi" -Force
}

$modelos = Join-Path $raiz 'motor\modelos'
New-Item -ItemType Directory -Force $modelos | Out-Null
Get-Verificado 'https://huggingface.co/onnx-community/depth-anything-v2-small/resolve/main/onnx/model.onnx' `
    "$modelos\depth_anything_v2_small.onnx" 'afb6a5c28f3b6bf1618c6e43f02073ef9dfdc70e937502d51603e57b0a1df10c' 'SHA256'
Get-Verificado 'https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx' `
    "$modelos\yunet.onnx" '8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4' 'SHA256'

Get-Verificado 'https://huggingface.co/Carve/LaMa-ONNX/resolve/main/lama_fp32.onnx' `
    "$modelos\lama.onnx" '1faef5301d78db7dda502fe59966957ec4b79dd64e16f03ed96913c7a4eb68d6' 'SHA256'

Get-Verificado 'https://github.com/danielgatis/rembg/releases/download/v0.0.0/BiRefNet-general-bb_swin_v1_tiny-epoch_232.onnx' `
    "$modelos\birefnet.onnx" '5600024376f572a557870a5eb0afb1e5961636bef4e1e22132025467d0f03333' 'SHA256'

$godot = Join-Path $raiz 'herramientas\godot'
New-Item -ItemType Directory -Force $godot | Out-Null
$exe = "$godot\Godot_v4.8-stable_win64.exe"
if (-not (Test-Path -LiteralPath $exe)) {
    Get-Verificado 'https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_win64.exe.zip' `
        "$godot\godot.zip" '77434f7784af1cdec189904028a8ba1fe491c101d95eed480f9fe09d960eb33c06bd1115b03f5ad70a644315973b869296eb1cc9b8be45940b0acce4a0dd9b7a' 'SHA512'
    Expand-Archive -LiteralPath "$godot\godot.zip" -DestinationPath $godot -Force
    Remove-Item -LiteralPath "$godot\godot.zip"
}
# Primera importacion del proyecto
Start-Process $exe -ArgumentList '--headless', '--path', "`"$raiz\godot`"", '--import' -Wait -WindowStyle Hidden
Write-Host 'Listo. Abre "Asomate 3D.bat".'
