# SteamCI.ps1

<#
.SYNOPSIS
    This script handles making and deploying multiple unity game builds to multiple platforms.  Right now the only supported platform is steam.

.DESCRIPTION
    This script handles making and deploying multiple unity game builds to multiple platforms.  Right now the only supported platform is steam.
    The config data for all possible builds are setup in an XML file that this script reads.
    An XML file is setup by default but you can change that value in this script or override it per call using a parameter.

.PARAMETER Build_Number
    The version number of this build, it is recommended to use x.y.z formating

.PARAMETER Build_Flags
    Tells the script which builds to select.  
    The builds settings are configured in the XML file and the Configuration/Build/Flag value must be entered here to select that build.
    You may select as many builds as you want.
    By default every build will go thourgh a Make and Deploy step, but these steps can be overriden using the -Dont_Make or -Dont_Deploy

.PARAMETER Verbose_Logging
    Prints out much more detailed info to the terminal.
    Useful for debugging this script.

.PARAMETER Dont_Make
    Tells the script to NOT run all selected builds through the Make step, this is where Unity creates a local build
    Useful if said builds already exist locally and just need to be Deployed
    This affect ALL SELECTED builds

.PARAMETER Dont_Deploy
    Tells the script to NOT run all selected builds through the Deploy step, this is where they are uploaded to their store pages
    Useful you just want to make local builds, or to manually test said build before Deploying
    This affect ALL SELECTED builds
    
.PARAMETER Steam_Prep
    Your steam account is secured with a 2FA called Steam Gaurd.
    If the device you are running this script on has never been signed in before you will need to approve it through your Steam Authenticator on your phone.
    If you don't authenticate in time your Deploy to Steam will fail.
    However, once your device has been authenticated once it should work again for all proceeding logins, this is an assumtion and has not been stress tested
    This flag is to force this device to attempt to login before deploying anything, allowing the user to be ready to authenticate it once so all future Deploys can work automatically.
    If you have already done this once on a given device you should not need to do it for future uses on the same device.

.PARAMETER Build_Description_Override
    This overrides the build description that appears for the given builds in your Steamworks backend.
    By default the build description has the following format (Game Name)_(OS)_(Build Number)_(Sku).
    NOTE: overriding this overrides it for ALL SELECTED builds.

.PARAMETER XML_PATH
    This is the absolute path to the XML file used to configure this script
    If you need to change this for a long term project it is recommended you modify the default value in this script via an IDE
    This is here if you simply want to change the XML file for a single call of this script

.EXAMPLE
    .\SteamCI.ps1 -Build_Number 1.0.2 -Build_Flags Win_Steam_Demo Win_Steam_FullGame
    This will Make and Deploy the builds Win_Steam_Demo and Win_Steam_FullGame
    Both will be deployed with the build number 1.0.2
    NOTE: exact Build_Flags available is subject to those setup in the XML file

.EXAMPLE
    .\SteamCI.ps1 -Build_Number 1.3.6 -Build_Flags Win_Steam_FullGame Mac_Steam_FullGame -Dont_Deploy
    This will Make the build Win_Steam_FullGame and Mac_Steam_FullGame
    Both will be made with the build number 1.0.2
    However, neither build will be deployed and will instead just sit on the local machine
    NOTE: exact Build_Flags available is subject to those setup in the XML file

.EXAMPLE
    .\SteamCI.ps1 -Build_Number 1.2.4 -Build_Flags Win_Steam_FullGame -Steam_Prep Build_Description_Override "Hello World" -XML_PATH "C:\Path\to\xml"
    NOTE: This fill require you to approve a steam login via you Steam Authenticator when prompted
    This will Make and Deploy the build Win_Steam_FullGame
    The build description on SteamWorks will read 
        "Hello World" 
    instead of the default 
        "GameName_Win_1.2.4_FullGame"
    This will allso take its config data from "C:\Path\to\xml" instead of the default
    NOTE: exact Build_Flags available is subject to those setup in the XML file at "C:\Path\to\xml"

#>

Param (
    [Parameter(Mandatory, HelpMessage="Enter the version number of this build x.y.z")]
    [string]$Build_Number,
    [Parameter(Mandatory, HelpMessage="Enter the names of the buid processes you want to run")]
    [string[]]$Build_Flags,
    [switch]$Verbose_Logging = $false,
    [switch]$Dont_Make = $false,
    [switch]$Dont_Deploy = $false,
    [switch]$Steam_Prep = $false,
    [string]$Build_Description_Override = "",
    [string]$XML_PATH = "project\FrostLoop\FrostLoop_Config.xml"
)

$OG_PATH = Get-Location


# UNITY ======================================================

function Build-From-Unity {
    
    param (
        [string]$unityDirPath,
        [string]$unityProjectPath,
        [string]$buildPath,
        [string]$buildNumber,
        [string]$platform,
        [string]$os,
        [string]$sku,
        [string]$buildProfileName,
        [string]$gameName
    )

    # Switches working directory to new one
    Set-Location -Path $unityDirPath

    Write-Host "Starting exporting from Unity the build $buildNumber $platform $os $sku using the build profile $buildProfileName"

    .\Unity.exe -executeMethod CICDManager.BuildForProfile_CLI $buildPath $buildNumber $platform $os $sku -activeBuildProfile "Assets\Settings\Build Profiles\$buildProfileName.asset" -quit -batchmode -projectPath $unityProjectPath -logFile C:\logs\buildlog.txt | Out-Null
    
    Write-Host "Finished exporting from Unity the build $buildPath $buildNumber $platform $os $sku using the build profile $buildProfileName"

    $filterPath = $buildPath + $buildNumber + "\" + $buildNumber + "_" + $platform + "_" + $os + "_" + $sku + "\" + $gameName + "_BurstDebugInformation_DoNotShip"

    if((Test-Path -Path $filterPath))
    {
        Remove-Item -Path $filterPath -Recurse
    }

    if ($lastexitcode -eq 1)
    {
        Write-Error "Build failed and returned exit code: $lastexitcode" -ErrorAction Stop
    }

    Set-Location -Path $OG_PATH
}

# STEAM ==============================================

function Copy-Into-SteamBuilder-Content {

    param (
        [string]$copyFromPath,
        [string]$steamBuilderDepotPath
    )

    Write-Host "Copying content into the SteamBuilder content folder"

    if (Test-Path -Path $copyFromPath)
    {
        if ($Verbose_Logging) {Write-Host "Removing old files"}
        Remove-Item -Path "$steamBuilderDepotPath\*" -Recurse

        Copy-Item -Path $copyFromPath\* -Destination $steamBuilderDepotPath -Recurse
        
        Write-Host "Copy successful"
    } else {
        Write-Error "No local build path found.  Double check $copyFromPath is valid" -ErrorAction Stop
    }
}

function Prep-Steam-Content-Builder {
    param (
        [string]$steamContentBuilderPath,
        [string]$steamAppID,
        [string]$buildDesription,
        [string]$buildBranch
    )
    
    $local_OG_App_Script_Path = $steamContentBuilderPath + "\scripts\app_" + $steamAppID + ".vdf"
    $copyAppScriptPath = $steamContentBuilderPath + "\scripts\app_" + $steamAppID + "_Copy.vdf"

    Write-Host "Prepping SteamContent Builder"

    if(Test-Path -Path $copyAppScriptPath)
    {
        if ($Verbose_Logging) {Write-Host "Removing old app script"}
        Remove-Item -Path $copyAppScriptPath
    }

    Copy-Item -Path $local_OG_App_Script_Path -Destination $copyAppScriptPath

    if(Test-Path -Path $copyAppScriptPath)
    {
        $regex="(?<=`"desc`" )`"(.+)`""
        (Get-Content -Raw $copyAppScriptPath) -replace $regex, "`"$buildDesription`"" | Set-Content $copyAppScriptPath

        $regex="(?<=`"setlive`" )`"`""
        (Get-Content -Raw $copyAppScriptPath) -replace $regex, "`"$buildBranch`"" | Set-Content $copyAppScriptPath

        Write-Host "Prep successful"
    }
    else {
        Write-Error "Failed to copy script 'app_$steamAppID.vdf' /n Double check that the path $local_OG_App_Script_Path is valid" -ErrorAction Stop
    }
}

function Prep-Steam {
    param (
        [string]$steamContentBuilderPath,    
        [string]$steamAccount,
        [string]$steamPW,
        [string]$steamGuardCode
    )
    
    Write-Host "Confirm steam login through your Steam Mobil app"

    $steamContentBuilderDir = $steamContentBuilderPath + "\builder"

    Set-Location -Path $steamContentBuilderDir

    .\steamcmd.exe +login $steamAccount $steamPW $steamGuardCode +quit

    Set-Location -Path $OG_PATH


}

function Upload-To-Steam {
    
    param (
        [string]$steamContentBuilderPath,
        [string]$steamAppID,
        [string]$steamAccount,
        [string]$steamPW,
        [string]$steamGuardCode
    )
    
    $copyAppScriptPath = $steamContentBuilderPath + "\scripts\app_" + $steamAppID + "_Copy.vdf"
    $steamContentBuilderDir = $steamContentBuilderPath + "\builder"

    Write-Host "Uploading build to steam"

    if(Test-Path -Path $copyAppScriptPath)
    {
        Set-Location -Path $steamContentBuilderDir

        .\steamcmd.exe +login $steamAccount +run_app_build $copyAppScriptPath +quit

        Set-Location -Path $OG_PATH

        Write-Host "Upload successful"
    }
    else {
        Write-Error "Failed to copy script 'app_$steamAppID.vdf' /n Double check that the path $copyAppScriptPath is valid" -ErrorAction Stop
    }
}

# XML =======================================

function Validate-XML-Constants {
    
    param (
        [string]$xmlPath
    )

    if(Test-Path -Path $xmlPath)
    {
        if($Verbose_Logging) {Write-Host "Validated that XML path $xmlPath exists"}
    } else {
        Write-Error "XML path $xmlPath does NOT exist.  Double check the `$XML_PATH value in this script" -ErrorAction Stop
    }
    
    [xml]$xml = Get-Content $xmlPath

    Write-Host "Validating XML Constants"

    # UnityConfig ===================================
    # $UnityConfig_DirPath = $xml.Configuration.UnityConfig.DirPath
    # if($UnityConfig_DirPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated that XML node Configuration.UnityConfig.DirPath exists"}
    # } else {
    #     Write-Error "XML node Configuration.UnityConfig.DirPath does NOT exists" -ErrorAction Stop
    # }
    # if(Test-Path -Path $UnityConfig_DirPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated Unity DirPath: $UnityConfig_DirPath"}
    # } else {
    #     Write-Error "Failed to find valid Unity DirPath: $UnityConfig_DirPath" -ErrorAction Stop
    # }
    Validate-XML-NodeExists $xml.Configuration "Configuration" -nodeShouldExist | Out-Null

    Validate-XML-NodeExists $xml.Configuration.Engine "Configuration.Engine" -nodeShouldExist | Out-Null

    Validate-XML-NodeExists $xml.Configuration.Engine.LocalBuildPath_BackSlash "Configuration.Engine.LocalBuildPath" -nodeShouldExist | Out-Null
    Validate-XMLNodeData-AsPath $xml.Configuration.Engine.LocalBuildPath_BackSlash "Engine LocalBuildPath" -pathShouldValidate | Out-Null

    $foundValidEngine = $false

    if(Validate-XML-NodeExists $xml.Configuration.Engine.UnityConfig "Configuration.Engine.UnityConfig")
    {
        Validate-XML-NodeExists $xml.Configuration.Engine.UnityConfig.DirPath "Configuration.Engine.UnityConfig.DirPath" -nodeShouldExist | Out-Null
        Validate-XMLNodeData-AsPath $xml.Configuration.Engine.UnityConfig.DirPath "Unity DirPath" -pathShouldValidate | Out-Null

        Validate-XML-NodeExists $xml.Configuration.Engine.UnityConfig.ProjectPath "Configuration.Engine.UnityConfig.ProjectPath" -nodeShouldExist | Out-Null
        Validate-XMLNodeData-AsPath $xml.Configuration.Engine.UnityConfig.ProjectPath "Unity ProjectPath" -pathShouldValidate | Out-Null
        
        $foundValidEngine = $true
    }

    if($foundValidEngine -eq $false)
    {
        Write-Error "Failed to find valid engine in Configuration.Engine" -ErrorAction Stop
    }

    # $UnityConfig_ProjectPath = $xml.Configuration.UnityConfig.ProjectPath
    # if($UnityConfig_ProjectPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated that XML node Configuration.UnityConfig.ProjectPath exists"}
    # } else {
    #     Write-Error "XML node Configuration.UnityConfig.ProjectPath does NOT exists" -ErrorAction Stop
    # }
    # if(Test-Path -Path $UnityConfig_ProjectPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated Unity ProjectPath: $UnityConfig_ProjectPath"}
    # } else {
    #     Write-Error "Failed to find valid Unity ProjectPath: $UnityConfig_ProjectPath" -ErrorAction Stop
    # }

    # $UnityConfig_LocalBuildPath = $xml.Configuration.UnityConfig.LocalBuildPath
    # if($UnityConfig_LocalBuildPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated that XML node Configuration.UnityConfig.LocalBuildPath exists"}
    # } else {
    #     Write-Error "XML node Configuration.UnityConfig.LocalBuildPath does NOT exists" -ErrorAction Stop
    # }
    # if(Test-Path -Path $UnityConfig_LocalBuildPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated Unity LocalBuildPath: $UnityConfig_LocalBuildPath"}
    # } else {
    #     Write-Error "Failed to find valid Unity LocalBuildPath: $UnityConfig_LocalBuildPath" -ErrorAction Stop
    # }

    # SteamConfig ====================================================
    # $SteamConfig_ContentBuilderPath = $xml.Configuration.SteamConfig.ContentBuilderPath
    # if($SteamConfig_ContentBuilderPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated that XML node Configuration.SteamConfig.ContentBuilderPath exists"}
    # } else {
    #     Write-Error "XML node Configuration.SteamConfig.ContentBuilderPath does NOT exists" -ErrorAction Stop
    # }
    # if(Test-Path -Path $SteamConfig_ContentBuilderPath)
    # {
    #     if($Verbose_Logging) {Write-Host "Validated Steam ContentBuilderPath: $SteamConfig_ContentBuilderPath"}
    # } else {
    #     Write-Error "Failed to find valid Steam ContentBuilderPath: $SteamConfig_ContentBuilderPath" -ErrorAction Stop
    # }
    Validate-XML-NodeExists $xml.Configuration.Platform "Configuration.Platform" -nodeShouldExist | Out-Null

    $foundValidPlatform = $false

    if(Validate-XML-NodeExists $xml.Configuration.Platform.SteamConfig "Configuration.Platform.SteamConfig")
    {
        Validate-XML-NodeExists $xml.Configuration.Platform.SteamConfig.ContentBuilderPath "Configuration.Platform.SteamConfig.ContentBuilderPath" -nodeShouldExist | Out-Null
        Validate-XMLNodeData-AsPath $xml.Configuration.Platform.SteamConfig.ContentBuilderPath "Steam ContentBuilderPath" -pathShouldValidate | Out-Null
        
        $foundValidPlatform = $true
    }

    if(Validate-XML-NodeExists $xml.Configuration.Platform.ItchConfig "Configuration.Platform.ItchConfig")
    {
        $foundValidPlatform = $true
    }

    if($foundValidPlatform -eq $false)
    {
        Write-Error "Failed to find valid platform in Configuration.Platform" -ErrorAction Stop
    }


    # ItchConfig ====================================================
    

    Write-Host "XML Constants Validated"

}

function Validate-XML-NodeExists {
    param (
        [string]$node,
        [string]$nodePath,
        [switch]$nodeShouldExist = $false
    )
    if($node)
    {
        if($Verbose_Logging) {Write-Host "Validated that XML node $nodePath exists"}
        return $true
    } else {
        if($nodeShouldExist) {Write-Error "XML node $nodePath does NOT exists" -ErrorAction Stop}
        return $false
    }
}

function Validate-XMLNodeData-AsPath {
    param (
        [string]$node,
        [string]$nodeName,
        [switch]$pathShouldValidate = $false
    )
    if(Test-Path -Path $node)
    {
        if($Verbose_Logging) {Write-Host "Validated $nodeName : $node"}
        return $true
    } else {
        if($pathShouldValidate) {Write-Error "Failed to find valid $nodeName : $node" -ErrorAction Stop}
        return $false
    }
}

function XML-Process {
    
    param (
        [string]$xmlPath,
        [string[]]$buildFlags
    )
    
    [xml]$xml = Get-Content $xmlPath

    $gameName = $xml.Configuration.GameName
    $engine = $xml.Configuration.Engine
    $platform = $xml.Configuration.Platform

    if($Steam_Prep)
    {
        $steamConfig = $platform.SteamConfig
        Prep-Steam -steamContentBuilderPath $steamConfig.ContentBuilderPath -steamAccount $steamConfig.Account -steamPW $steamConfig.PassWord -steamGuardCode $steamConfig.SteamGuardCode
    }

    $localBuildDir = $engine.LocalBuildPath_BackSlash + $Build_Number
    
    if(-Not (Test-Path -Path $localBuildDir))
    {
        New-Item -Path $localBuildDir -ItemType Directory | Out-Null
    }

    $buildNotesPath = $localBuildDir + "\Build Notes.txt"
    if(-Not (Test-Path -Path $buildNotesPath))
    {
        New-Item -Path $buildNotesPath -ItemType File | Out-Null
    }

    $manifestPath = $localBuildDir + "\Manifest.xml"
    if(-Not (Test-Path -Path $manifestPath))
    {
        Make-Manifest $localBuildDir
    }
    [xml]$manifest = Get-Content $manifestPath

    $xml.Configuration.Build | ForEach-Object {
        $build = $_
        $buildFlags.ForEach({
            if($build.Flag -eq $_)
            {
                Write-Host "Starting build process for flag: $_"

                $currentBuildName = $Build_Number + "_" + $build.Local.Platform + "_" + $build.Local.OS + "_" + $build.Local.Sku
                
                if(-Not(Does-Manifest-Have-Build -manifestPath $manifestPath -manifest $manifest -buildName $currentBuildName))
                {
                    Add-Build-To-Manifest -manifestPath $manifestPath -manifest $manifest -buildName $currentBuildName
                }


                if($Dont_Make -eq $false)
                {
                    Make-Build -engine $engine -buildLocal $build.Local -gameName $gameName
                }
                
                if($Dont_Deploy -eq $false)
                {
                    $localBuildPath = $localBuildDir + "\" + $currentBuildName
                    
                    $buildDescription = ""

                    if($Build_Description_Override -eq "")
                    {
                        $buildDescription = $gameName + "_" + $currentBuildName
                    } else {
                        $buildDescription = $Build_Description_Override
                    }
                    

                    Deploy-Build -platform $platform -build $build -localBuildPath $localBuildPath -buildDescription $buildDescription
                
                    Edit-Manifest-Build-Deployed-Status -manifestPath $manifestPath -manifest $manifest -buildName $currentBuildName -buildStatus "True"
                }

                Write-Host "Finished build process for flag: $_"
            }
        })
    }

}

# Manifest =================================

function Make-Manifest {
    param(
        [string]$buildDirPath
    )

    # Make new file in dir

    $newManifestPath = $buildDirPath + "\Manifest.xml"

    if((Test-Path -Path newManifestPath) -eq $false)
    {
        # 1. Create a new XML document object
        $xmlDoc = New-Object -TypeName System.Xml.XmlDocument

        # 2. Add an XML declaration
        $xmlDeclaration = $xmlDoc.CreateXmlDeclaration("1.0", "UTF-8", $null)
        $xmlDoc.AppendChild($xmlDeclaration) | Out-Null

        # 3. Create the root node and append it
        $root = $xmlDoc.CreateElement("Builds")
        $root.InnerText = ""
        $xmlDoc.AppendChild($root) | Out-Null

        # 4. Save the XML document to a file
        $xmlDoc.Save($newManifestPath)
    }
}

function Add-Build-To-Manifest {
    param(
        [string]$manifestPath,
        [xml]$manifest,
        [string]$buildName,
        [string]$buildStatus = "False"
    )

    $builds = $manifest.SelectSingleNode("//Builds")

    $build = $manifest.CreateElement("Build")
    $build.InnerText = ""

    $build_name = $manifest.CreateElement("Name")
    $build_name.InnerText = $buildName

    $build_status = $manifest.CreateElement("Deployed")
    $build_status.InnerText = $buildStatus

    $build.AppendChild($build_name) | Out-Null
    $build.AppendChild($build_status) | Out-Null


    $builds.AppendChild($build) | Out-Null

    $manifest.Save($manifestPath)
}

function Does-Manifest-Have-Build {
    param(
        [string]$manifestPath,
        [System.Xml.XmlDocument]$manifest,
        [string]$buildName
    )

    $builds = $manifest.SelectSingleNode("//Builds")

    if($Verbose_Logging) {Write-Host "Does Manifest Have Build"}
    if($Verbose_Logging) {Write-Host "Looking for build name :$buildName"}

    $builds.Build | ForEach-Object {
        $build = $_

        if($Verbose_Logging) {Write-Host "Checking :" $build.Name}

        if($build.Name -eq $buildName)
        {
            if($Verbose_Logging) {Write-Host "Yes it does have the build :$buildName"}
            return $true
        }
    }
    if($Verbose_Logging) {Write-Host "No it does NOT have the build :$buildName"}
    return $false
}

function Edit-Manifest-Build-Deployed-Status {
    param(
        [string]$manifestPath,
        [System.Xml.XmlDocument]$manifest,
        [string]$buildName = "",
        [string]$buildStatus = "False"
    )

    $builds = $manifest.SelectSingleNode("//Builds")

    if($Verbose_Logging) {Write-Host "Edit Manifest Build Deployed Status"}
    if($Verbose_Logging) {Write-Host "Looking for build name :$buildName"}

    $builds.Build | ForEach-Object {
        $build = $_

        if($Verbose_Logging) {Write-Host "Checking :" $build.Name}

        if($build.Name -eq $buildName)
        {
            if($Verbose_Logging) {Write-Host "Found valid build"}
            $build.Deployed = $buildStatus
        }
    }

    $manifest.Save($manifestPath)
}

function Is-Manifest-Build-Deployed {
    param(
        [string]$manifestPath,
        [xml]$manifest,
        [string]$buildName
    )

    $builds = $manifest.SelectSingleNode("//Builds")

    if($Verbose_Logging) {Write-Host "Is Manifest Build Deployed"}
    if($Verbose_Logging) {Write-Host "Looking for build name :$buildName"}

    $builds.Build | ForEach-Object {
        $build = $_

        if($Verbose_Logging) {Write-Host "Checking :" $build.Name}

        if($build.Name -eq $buildName)
        {
            if($build.Deployed -eq "True"){
                if($Verbose_Logging) {Write-Host "Yes Build is deployed"}
                return $true
            }
            else {
                if($Verbose_Logging) {Write-Host "No Build is not deployed"}
                return $false
            }
        }
    }
    if($Verbose_Logging) {Write-Host "No Valid Build Found matching :$buildName"}
    return $false
}

# Make ======================================

function Make-Build {
    
    param (
        [System.Xml.XmlElement]$engine,
        [System.Xml.XmlElement]$buildLocal,
        [string]$gameName
    )

    if ($buildLocal.Unity)
    {
        $unityConfig = $engine.UnityConfig
        $unityBuild = $buildLocal.Unity
        Build-From-Unity -unityDirPath $unityConfig.DirPath -unityProjectPath $unityConfig.ProjectPath -buildPath $engine.LocalBuildPath_ForwardSlash -buildNumber $Build_Number -platform $unityBuild.platform -os $unityBuild.OS -sku $unityBuild.Sku -buildProfileName $unityBuild.BuildProfile -gameName $gameName 
    }

}

# Deploy ======================================

function Deploy-Build {

    param (
        [System.Xml.XmlElement]$platform,
        [System.Xml.XmlElement]$build,
        [string]$localBuildPath,
        [string]$buildDescription
    )
    
    if ($build.Remote.Steam)
    {
        Deploy-To-Steam -steamConfig $platform.SteamConfig -steamBuild $build.Remote.Steam -localBuildPath $localBuildPath -buildDescription $buildDescription
    }
    if ($build.Remote.Itch) {
        Deploy-To-Itch -itchConfig $platform.ItchConfig -itchBuild $build.Remote.Itch -localBuildPath $localBuildPath
    }

}

function Deploy-To-Steam {

    param (
        [System.Xml.XmlElement]$steamConfig,
        [System.Xml.XmlElement]$steamBuild,
        [string]$localBuildPath,
        [string]$buildDescription
    )

    $localSteamDepotPath = $steamConfig.ContentBuilderPath + $steamBuild.LocalDepotPath

    Copy-Into-SteamBuilder-Content -copyFromPath $localBuildPath -steamBuilderDepotPath $localSteamDepotPath | Out-Null

    Prep-Steam-Content-Builder -steamContentBuilderPath $steamConfig.ContentBuilderPath -steamAppID $steamBuild.SteamAppId -buildDesription $buildDescription -buildBranch $steamBuild.SteamBranch | Out-Null

    Upload-To-Steam -steamContentBuilderPath $steamConfig.ContentBuilderPath -steamAppID $steamBuild.SteamAppId -steamAccount $steamConfig.Account -steamPW $steamConfig.PassWord -steamGuardCode $steamConfig.SteamGuardCode
}

function Deploy-To-Itch {
    
    param (
        [System.Xml.XmlElement]$itchConfig,
        [System.Xml.XmlElement]$itchBuild,
        [string]$localBuildPath
    )
    
    $butlerData = $itchConfig.UserName + "/" + $itchBuild.game + ":" + $itchBuild.channel

    butler push $localBuildPath $butlerData
}


Write-Host "Begining Steam CI"

Validate-XML-Constants -xmlPath $XML_PATH

XML-Process -xmlPath $XML_PATH -buildFlags $Build_Flags

Write-Host "Steam CI Finished"
