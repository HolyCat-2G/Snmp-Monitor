param(
    [string]$ConfigFile = "default.json",
    [string]$HostAddress = "127.0.0.1",
    [int]$Interval = 1,
    [string]$device = "Без имени",
    [string]$version = "1.0.0"
)

# Функция для загрузки конфигурации
function Get-MonitoringConfig {
    param([string]$ConfigPath)

    if (-not (Test-Path $ConfigPath)) {
        Write-Host "ОШИБКА: Файл конфигурации '$ConfigPath' не найден!" -ForegroundColor Red
        return $null
    }

    # Получение имени устройства из конфигурации
    $device = (Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json).device
    try {
        $jsonContent = Get-Content -Path $ConfigPath -Raw -Encoding UTF8
        $config = $jsonContent | ConvertFrom-Json -AsHashtable

        # Преобразуем структуру в плоский массив с группами
        $monitoringConfig = @()
        foreach ($group in $config.GetEnumerator()) {
            # Пропускаем ключ "device"
            if ($group.Key -eq "device") { continue }
            foreach ($item in $group.Value) {
                $item["Group"] = $group.Key
                $monitoringConfig += $item
            }
        }

        return $monitoringConfig, $device
    }
    catch {
        Write-Host "ОШИБКА загрузки конфигурации: $_" -ForegroundColor Red
        return $null
    }
}

# Функция для выполнения SNMP Walk с фиксированным широким диапазоном
function Get-SNMPValues {
    param([string]$HostAddress)

    try {
        # Фиксированный широкий диапазон, чтобы захватить все OID
        $result = SnmpWalk -r:$HostAddress -v:2c -os:".1.3.6.1.4.1.51315.2.1.2.0" -op:".1.3.6.1.4.1.51315.2.1.2.99"
        return $result
    }
    catch {
        Write-Host "Ошибка SNMP Walk: $_" -ForegroundColor Red
        return @()
    }
}

# Функция для получения значения по OID
function Get-OIDValue {
    param([string]$OID, [array]$Result)

    foreach ($line in $Result) {
        if ($line -match "OID=$OID, Type=(\w+), Value=([-\d]+)") {
            return [int]$matches[2]
        }
    }
    return $null
}

# Функция для форматирования значения
function Format-Value {
    param(
        [int]$Value,
        [hashtable]$Config
    )

    if ($Config.ValueMap -and $Config.ValueMap.ContainsKey("$Value")) {
        $mapping = $Config.ValueMap["$Value"]
        return @{
            Text     = $mapping.Text
            Color    = $mapping.Color
            RawValue = $Value
        }
    }
    elseif ($Config.Unit) {
        $color = "White"
        if ($Config.Description -eq "Текущая температура") {
            if ($Value -lt 0) { $color = "Blue" }
            elseif ($Value -gt 50) { $color = "Red" }
            else { $color = "Green" }
        }
        return @{
            Text     = "$Value$($Config.Unit)"
            Color    = $color
            RawValue = $Value
        }
    }
    else {
        return @{
            Text     = $Value.ToString()
            Color    = "White"
            RawValue = $Value
        }
    }
}

# Функция для отрисовки интерфейса
function Show-MonitoringInterface {
    param(
        [array]$Result,
        [array]$Config,
        [string]$HostAddress,
        [int]$Interval
    )

    Clear-Host
    Write-Host "МОНИТОРИНГ SNMP УСТРОЙСТВА: $device" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Время: $(Get-Date)" -ForegroundColor Green
    Write-Host "Хост: $HostAddress" -ForegroundColor Green
    Write-Host ("=" * 80)

    # Группируем по категориям
    $groups = $Config | Group-Object Group

    foreach ($group in $groups) {
        Write-Host "`n$($group.Name):" -ForegroundColor Cyan
        Write-Host ("-" * 60)

        foreach ($item in $group.Group) {
            $value = Get-OIDValue -OID $item.OID -Result $Result

            if ($null -ne $value) {
                $formatted = Format-Value -Value $value -Config $item
                $output = "  {0,-40} : {1,-20}" -f $item.Description, $formatted.Text
                Write-Host $output -ForegroundColor $formatted.Color
            }
            else {
                $output = "  {0,-40} : {1,-20}" -f $item.Description, "Н/Д"
                Write-Host $output -ForegroundColor Gray
            }
        }
    }

    Write-Host ("`n" + "=" * 80)
    Write-Host "Автообновление через $Interval сек | Ctrl+C для выхода" -ForegroundColor Gray
}

# Функция для показа справки
function Show-Help {
    Write-Host "Использование:" -ForegroundColor Yellow
    Write-Host "  .\SnmpMonitor.ps1 [-ConfigFile <файл>] [-HostAddress <адрес>] [-Interval <секунды>]" -ForegroundColor White
    Write-Host ""
    Write-Host "Параметры:" -ForegroundColor Yellow
    Write-Host "  -ConfigFile    Путь к файлу конфигурации JSON (по умолчанию: $ConfigFile)" -ForegroundColor White
    Write-Host "  -HostAddress   IP-адрес или hostname устройства (по умолчанию: $HostAddress)" -ForegroundColor White
    Write-Host "  -Interval      Интервал обновления в секундах (по умолчанию: $Interval)" -ForegroundColor White
    Write-Host ""
    Write-Host "Примеры:" -ForegroundColor Yellow
    Write-Host "  .\SnmpMonitor.ps1" -ForegroundColor White
    Write-Host "  .\SnmpMonitor.ps1 -ConfigFile buk3u.json -HostAddress 127.0.0.1" -ForegroundColor White
    Write-Host "  .\SnmpMonitor.ps1 -HostAddress 192.168.1.100 -Interval 5" -ForegroundColor White
    Write-Host "  .\SnmpMonitor.ps1 -ConfigFile different_device.json -HostAddress 10.20.46.188 -Interval 2" -ForegroundColor White
}

# Основной цикл мониторинга
try {
    # Показываем справку если запрошена помощь
    if ($Help -or $args -contains "-?" -or $args -contains "-h" -or $args -contains "--help") {
        Show-Help
        exit 0
    }

    # Загружаем конфигурацию
    $monitoringConfig, $device = Get-MonitoringConfig -ConfigPath $ConfigFile
    if (-not $monitoringConfig) {
        Write-Host "Не удалось загрузить конфигурацию. Выход." -ForegroundColor Red
        exit 1
    }

    Write-Host "Запуск SNMP Monitor v$version..." -ForegroundColor Yellow
    Write-Host "Конфигурация: $ConfigFile" -ForegroundColor Gray
    Write-Host "Хост: $HostAddress" -ForegroundColor Gray
    Write-Host "Интервал: $Interval сек" -ForegroundColor Gray
    Write-Host ""

    while ($true) {
        try {
            $result = Get-SNMPValues -HostAddress $HostAddress
            Show-MonitoringInterface -Result $result -Config $monitoringConfig -HostAddress $HostAddress -Interval $Interval
        }
        catch {
            Write-Host "`nОШИБКА выполнения запроса: $_" -ForegroundColor Red
        }

        Start-Sleep -Seconds $Interval
    }
}
catch {
    Write-Host "Ошибка инициализации: $_" -ForegroundColor Red
    Write-Host "Нажмите любую клавишу для выхода..." -ForegroundColor Yellow
    $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
}