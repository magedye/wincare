#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop

function Get-WinCareInstallerProducts {
    param([string]$Code='',[int]$Context=2)
    $installer=New-Object -ComObject WindowsInstaller.Installer
    try {
        $products=$installer.ProductsEx($Code,'',$Context)
        try {
            foreach($product in $products) {
                try {
                    $type=$product.GetType()
                    $productCode=$type.InvokeMember('ProductCode','GetProperty',$null,$product,$null)
                    $scope=$type.InvokeMember('Context','GetProperty',$null,$product,$null)
                    $state=$type.InvokeMember('State','GetProperty',$null,$product,$null)
                    if ($state -ne 5) { continue }
                    [pscustomobject]@{Code=$productCode;Context=$scope;
                        Name=$product.InstallProperty('InstalledProductName');Version=$product.InstallProperty('VersionString');
                        Publisher=$product.InstallProperty('Publisher');CachedPackage=$product.InstallProperty('LocalPackage');
                        Transforms=$product.InstallProperty('Transforms')}
                } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($product) }
            }
        } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($products) }
    } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($installer) }
}

function Test-WinCareMsiIdentity {
    param([object]$Product)
    return ($Product.Context -eq 2 -and $Product.Name -and $Product.CachedPackage -and -not $Product.Transforms -and
        $Product.Publisher -notmatch '^(?i:Microsoft(?: Corporation)?)$' -and
        $Product.Name -notmatch '(?i:driver|security update|runtime|redistributable)')
}

function Get-WinCareMsiApplications {
    foreach($product in Get-WinCareInstallerProducts | Select-Object -First 500) {
        [pscustomobject]@{Kind='Installed program';Name=$product.Name;Source='Windows Installer';State='Current user';
            Detail=$product.Version;Publisher=$product.Publisher;ProductCode=$product.Code;
            ActionId=if(Test-WinCareMsiIdentity $product){'WinCare.App.RemoveMsi'};ActionTarget=$product.Code}
    }
}

function Get-WinCareMsiTarget {
    param([string]$Code)
    if ($Code -notmatch '^\{[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\}$') { throw 'Select one exact Windows Installer product code.' }
    $products=@(Get-WinCareInstallerProducts -Code $Code -Context 7)
    if ($products.Count -ne 1 -or -not (Test-WinCareMsiIdentity $products[0])) {
        throw 'Select a single unmanaged Windows Installer product installed for the current user.'
    }
    $product=$products[0]
    $cache=Resolve-WinCareLocalPath -Path $product.CachedPackage
    $installerRoot=Join-Path (Split-Path -LiteralPath ([Environment]::SystemDirectory)) 'Installer'
    if ((Split-Path -LiteralPath $cache) -ine $installerRoot -or [IO.Path]::GetExtension($cache) -ine '.msi') {
        throw 'Select an application with a verified local Windows Installer cache.'
    }
    $installer=New-Object -ComObject WindowsInstaller.Installer
    try {
        $database=$installer.OpenDatabase($cache,0)
        try {
            foreach($table in @('CustomAction','ServiceControl','ServiceInstall','RemoveFile','RemoveRegistry','RemoveIniFile')) {
                if ($database.GetType().InvokeMember('TablePersistent','GetProperty',$null,$database,@($table)) -ne 2) {
                    throw 'The application is protected or uses an unsupported uninstall package.'
                }
            }
            $view=$database.OpenView('SELECT `Property`, `Value` FROM `Property` WHERE `Property` = ''ARPNOREMOVE'' OR `Property` = ''ARPSYSTEMCOMPONENT''')
            try {
                $null=$view.Execute()
                if ($view.Fetch()) { throw 'The application is protected or its installer hides removal.' }
            } finally { $null=$view.Close(); $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($view) }
        } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($database) }
    } finally { $null=[Runtime.InteropServices.Marshal]::ReleaseComObject($installer) }
    return [pscustomobject]@{Name=$product.Name;ProductCode=$product.Code;Version=$product.Version;
        Publisher=$product.Publisher;Scope='Current-user unmanaged MSI';Fingerprint=(Get-FileHash -LiteralPath $cache -Algorithm SHA256).Hash}
}

function Remove-WinCareMsiApplication {
    param([object]$Snapshot)
    $fresh=Get-WinCareMsiTarget -Code $Snapshot.ProductCode
    if ($fresh.Fingerprint -cne $Snapshot.Fingerprint -or $fresh.Name -cne $Snapshot.Name -or $fresh.Version -cne $Snapshot.Version) {
        throw 'The preview is stale. The installed application changed.'
    }
    $executable=Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
    $arguments="/x $($fresh.ProductCode) /quiet /norestart MSIRESTARTMANAGERCONTROL=Disable"
    $process=Start-Process -FilePath $executable -ArgumentList $arguments -PassThru -WindowStyle Hidden
    try {
        if (-not $process.WaitForExit(35000)) {
            return [pscustomobject]@{Verified=$false;Detail='Windows Installer is still working. Refresh the inventory before trying again.'}
        }
        $remaining=@(Get-WinCareInstallerProducts -Code $fresh.ProductCode -Context 7)
        $verified=$process.ExitCode -eq 0 -and $remaining.Count -eq 0
        $detail=if($verified){'Windows Installer completed and the exact installation is absent.'}
            else{"Windows Installer returned $($process.ExitCode). Review the installation state before continuing."}
        return [pscustomobject]@{Verified=$verified;Detail=$detail}
    } finally { $process.Dispose() }
}

Export-ModuleMember -Function Get-WinCareMsiApplications,Get-WinCareMsiTarget,Remove-WinCareMsiApplication
