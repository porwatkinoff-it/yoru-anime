from pathlib import Path
import plistlib
p=Path(__file__).parent
ids={k:f'{i:024X}' for i,k in enumerate(['project','main','sourcegroup','products','app','target','sources','frameworks','resources','configs','tconfigs','debug','release','tdbg','trel','api','appswift','player','apiBuild','appBuild','playerBuild','vlc','vlcBuild','frameworkgroup','embed','vlcEmbed','assets','assetsBuild','sync','syncBuild','screens','screensBuild','downloads','downloadsBuild','servers','serversBuild','update','updateBuild','manga','mangaBuild','mangaViews','mangaViewsBuild','reader','account','accountBuild','readerBuild','activity','activityBuild','wActivityBuild','widgetSwift','widgetSwiftBuild','widgetGroup','widgetApp','widgetTarget','wSources','wFrameworks','wConfigs','wDebug','wRelease','widgetEmbed','embedExt','dependency','proxy','shiki','shikiBuild','pip','pipBuild','subs','subsBuild','lang','langBuild','words','wordsBuild','enStrings','enStringsBuild','ruStrings','ruStringsBuild'],1)}
def I(k):return ids[k]
obj={}
def add(k,s):obj[I(k)]=s
add('project',f'isa=PBXProject; buildConfigurationList={I("configs")}; compatibilityVersion="Xcode 14.0"; mainGroup={I("main")}; productRefGroup={I("products")}; projectDirPath=""; targets=({I("target")},{I("widgetTarget")}); attributes={{LastUpgradeCheck=1600;}};')
add('main',f'isa=PBXGroup; children=({I("sourcegroup")},{I("widgetGroup")},{I("frameworkgroup")},{I("assets")},{I("products")}); sourceTree="<group>";')
add('sourcegroup',f'isa=PBXGroup; path=NightAnime; sourceTree="<group>"; children=({I("api")},{I("appswift")},{I("player")},{I("sync")},{I("screens")},{I("downloads")},{I("servers")},{I("update")},{I("manga")},{I("mangaViews")},{I("reader")},{I("account")},{I("activity")},{I("shiki")},{I("pip")},{I("subs")},{I("lang")},{I("words")},{I("enStrings")},{I("ruStrings")});')
add('frameworkgroup',f'isa=PBXGroup; name=Frameworks; sourceTree="<group>"; children=({I("vlc")});')
add('products',f'isa=PBXGroup; name=Products; sourceTree="<group>"; children=({I("app")},{I("widgetApp")});')
# Live Activity: расширение YoruWidget (Dynamic Island и экран блокировки). Тип DownloadAttributes общий для обеих целей.
add('widgetGroup',f'isa=PBXGroup; path=YoruWidget; sourceTree="<group>"; children=({I("widgetSwift")});')
add('widgetApp','isa=PBXFileReference; explicitFileType="wrapper.app-extension"; path=YoruWidget.appex; sourceTree=BUILT_PRODUCTS_DIR;')
add('widgetSwift','isa=PBXFileReference; lastKnownFileType=sourcecode.swift; path=YoruWidget.swift; sourceTree="<group>";')
add('widgetSwiftBuild',f'isa=PBXBuildFile; fileRef={I("widgetSwift")};')
add('wActivityBuild',f'isa=PBXBuildFile; fileRef={I("activity")};')
add('widgetEmbed',f'isa=PBXBuildFile; fileRef={I("widgetApp")}; settings={{ATTRIBUTES=(RemoveHeadersOnCopy);}};')
add('embedExt',f'isa=PBXCopyFilesBuildPhase; buildActionMask=2147483647; dstPath=""; dstSubfolderSpec=13; files=({I("widgetEmbed")}); name="Embed App Extensions"; runOnlyForDeploymentPostprocessing=0;')
add('wSources',f'isa=PBXSourcesBuildPhase; buildActionMask=2147483647; files=({I("widgetSwiftBuild")},{I("wActivityBuild")}); runOnlyForDeploymentPostprocessing=0;')
add('wFrameworks','isa=PBXFrameworksBuildPhase; buildActionMask=2147483647; files=(); runOnlyForDeploymentPostprocessing=0;')
add('widgetTarget',f'isa=PBXNativeTarget; buildConfigurationList={I("wConfigs")}; buildPhases=({I("wSources")},{I("wFrameworks")}); buildRules=(); dependencies=(); name=YoruWidget; productName=YoruWidget; productReference={I("widgetApp")}; productType="com.apple.product-type.app-extension";')
add('proxy',f'isa=PBXContainerItemProxy; containerPortal={I("project")}; proxyType=1; remoteGlobalIDString={I("widgetTarget")}; remoteInfo=YoruWidget;')
add('dependency',f'isa=PBXTargetDependency; target={I("widgetTarget")}; targetProxy={I("proxy")};')
add('wConfigs',f'isa=XCConfigurationList; buildConfigurations=({I("wDebug")},{I("wRelease")}); defaultConfigurationIsVisible=0; defaultConfigurationName=Release;')
for key,name in [('wDebug','Debug'),('wRelease','Release')]:add(key,f'isa=XCBuildConfiguration; name={name}; buildSettings={{'+('SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG; SWIFT_OPTIMIZATION_LEVEL="-Onone"; ' if name=='Debug' else 'SWIFT_OPTIMIZATION_LEVEL="-O"; SWIFT_COMPILATION_MODE=wholemodule; ')+'PRODUCT_BUNDLE_IDENTIFIER=com.resvvt.nightanime.ios.downloads; PRODUCT_NAME=YoruWidget; INFOPLIST_FILE=YoruWidget/Info.plist; TARGETED_DEVICE_FAMILY="1,2"; IPHONEOS_DEPLOYMENT_TARGET=17.0; SWIFT_VERSION=5.0; CODE_SIGNING_ALLOWED=NO; SKIP_INSTALL=YES; APPLICATION_EXTENSION_API_ONLY=YES; ENABLE_DEBUG_DYLIB=NO; ENABLE_PREVIEWS=NO; LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks";};')
add('app','isa=PBXFileReference; explicitFileType=wrapper.application; path="Night Anime.app"; sourceTree=BUILT_PRODUCTS_DIR;')
for k,n in [('api','API.swift'),('appswift','NightAnimeApp.swift'),('player','NativePlayer.swift'),('sync','Sync.swift'),('screens','Screens.swift'),('downloads','Downloads.swift'),('servers','Servers.swift'),('update','Update.swift'),('manga','Manga.swift'),('mangaViews','MangaViews.swift'),('reader','MangaReader.swift'),('account','Account.swift'),('activity','DownloadActivity.swift'),('shiki','Shikimori.swift'),('pip','PictureInPicture.swift'),('subs','Subtitles.swift'),('lang','Lang.swift')]: add(k,f'isa=PBXFileReference; lastKnownFileType=sourcecode.swift; path={n}; sourceTree="<group>";')
for k,r in [('apiBuild','api'),('appBuild','appswift'),('playerBuild','player'),('vlcBuild','vlc'),('syncBuild','sync'),('screensBuild','screens'),('downloadsBuild','downloads'),('serversBuild','servers'),('updateBuild','update'),('mangaBuild','manga'),('mangaViewsBuild','mangaViews'),('readerBuild','reader'),('accountBuild','account'),('activityBuild','activity'),('shikiBuild','shiki'),('pipBuild','pip'),('subsBuild','subs'),('langBuild','lang')]:add(k,f'isa=PBXBuildFile; fileRef={I(r)};')
add('vlc','isa=PBXFileReference; lastKnownFileType=wrapper.xcframework; path="../reference/MobileVLCKit.xcframework"; sourceTree="<group>";')
add('vlcEmbed',f'isa=PBXBuildFile; fileRef={I("vlc")}; settings={{ATTRIBUTES=(RemoveHeadersOnCopy);}};')
add('embed',f'isa=PBXCopyFilesBuildPhase; buildActionMask=2147483647; dstPath=""; dstSubfolderSpec=10; files=({I("vlcEmbed")}); name="Embed Frameworks"; runOnlyForDeploymentPostprocessing=0;')
add('sources',f'isa=PBXSourcesBuildPhase; buildActionMask=2147483647; files=({I("apiBuild")},{I("appBuild")},{I("playerBuild")},{I("syncBuild")},{I("screensBuild")},{I("downloadsBuild")},{I("serversBuild")},{I("updateBuild")},{I("mangaBuild")},{I("mangaViewsBuild")},{I("readerBuild")},{I("accountBuild")},{I("activityBuild")},{I("shikiBuild")},{I("pipBuild")},{I("subsBuild")},{I("langBuild")}); runOnlyForDeploymentPostprocessing=0;')
add('frameworks',f'isa=PBXFrameworksBuildPhase; buildActionMask=2147483647; files=({I("vlcBuild")}); runOnlyForDeploymentPostprocessing=0;')
add('assets','isa=PBXFileReference; lastKnownFileType=folder.assetcatalog; path=NightAnime/Assets.xcassets; sourceTree="<group>";')
add('assetsBuild',f'isa=PBXBuildFile; fileRef={I("assets")};')
# Словарь английского интерфейса общий с Android; папки языков нужны системе, чтобы выбрать язык, и для её вопросов о доступе.
add('words','isa=PBXFileReference; lastKnownFileType=text.json; name=en.json; path=../i18n/en.json; sourceTree=SOURCE_ROOT;')
for k in ['en','ru']: add(k+'Strings',f'isa=PBXFileReference; lastKnownFileType=folder; path={k}.lproj; sourceTree="<group>";')
for k in ['words','enStrings','ruStrings']: add(k+'Build',f'isa=PBXBuildFile; fileRef={I(k)};')
add('resources',f'isa=PBXResourcesBuildPhase; buildActionMask=2147483647; files=({I("assetsBuild")},{I("wordsBuild")},{I("enStringsBuild")},{I("ruStringsBuild")}); runOnlyForDeploymentPostprocessing=0;')
add('target',f'isa=PBXNativeTarget; buildConfigurationList={I("tconfigs")}; buildPhases=({I("sources")},{I("frameworks")},{I("resources")},{I("embed")},{I("embedExt")}); buildRules=(); dependencies=({I("dependency")}); name=NightAnime; productName="Night Anime"; productReference={I("app")}; productType="com.apple.product-type.application";')
for key,configs in [('configs',['debug','release']),('tconfigs',['tdbg','trel'])]:add(key,'isa=XCConfigurationList; buildConfigurations=('+','.join(I(c) for c in configs)+'); defaultConfigurationIsVisible=0; defaultConfigurationName=Release;')
for key,name in [('debug','Debug'),('release','Release')]:add(key,f'isa=XCBuildConfiguration; name={name}; buildSettings={{SDKROOT=iphoneos; IPHONEOS_DEPLOYMENT_TARGET=17.0; CLANG_ENABLE_MODULES=YES; SWIFT_VERSION=5.0;}};')
# Ключи приложения Шикимори (OAuth) — только из локального shikimori.local.json в корне репозитория (он в .gitignore).
# Попадают в сгенерированный проект (тоже в .gitignore), в Info.plist остаются только ссылки $(SHIKI_…).
import json,re
_sk=p.parent/'shikimori.local.json'
_s=json.loads(_sk.read_text()) if _sk.exists() else {}
_ok=lambda v:isinstance(v,str) and re.fullmatch(r'[A-Za-z0-9_\-]{8,128}',v)
shiki=f'SHIKI_CLIENT_ID="{_s["client_id"]}"; SHIKI_CLIENT_SECRET="{_s["client_secret"]}"; ' if _ok(_s.get('client_id')) and _ok(_s.get('client_secret')) else 'SHIKI_CLIENT_ID=""; SHIKI_CLIENT_SECRET=""; '
# Время сборки видно в «Аккаунтах»: тестовые сборки одной версии иначе не различить. Как и ключи, в Info.plist остаётся ссылка.
from datetime import datetime
shiki+=f'YORU_BUILD_DATE="{datetime.now():%d.%m.%Y %H:%M}"; '
links='$(inherited) -ObjC -lc++ -lxml2 -lz -lbz2 -liconv -framework QuartzCore -framework CoreText -framework AVFoundation -framework Security -framework CFNetwork -framework AudioToolbox -framework OpenGLES -framework CoreGraphics -framework VideoToolbox -framework CoreMedia'
for key,name in [('tdbg','Debug'),('trel','Release')]:add(key,f'isa=XCBuildConfiguration; name={name}; buildSettings={{'+('SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG; SWIFT_OPTIMIZATION_LEVEL="-Onone"; ' if name=='Debug' else 'SWIFT_OPTIMIZATION_LEVEL="-O"; ENABLE_DEBUG_DYLIB=NO; ENABLE_PREVIEWS=NO; SWIFT_COMPILATION_MODE=wholemodule; ')+shiki+f'ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon; PRODUCT_BUNDLE_IDENTIFIER=com.resvvt.nightanime.ios; PRODUCT_NAME="Night Anime"; INFOPLIST_FILE=NightAnime/Info.plist; TARGETED_DEVICE_FAMILY="1,2"; SWIFT_VERSION=5.0; CODE_SIGNING_ALLOWED=NO; ENABLE_BITCODE=NO; OTHER_LDFLAGS="{links}"; LD_RUNPATH_SEARCH_PATHS="$(inherited) @executable_path/Frameworks";}};')
(p/'NightAnime.xcodeproj/project.pbxproj').write_text('// !$*UTF8*$!\n{archiveVersion=1;classes={};objectVersion=56;objects={\n'+'\n'.join(k+'={'+v+'};' for k,v in obj.items())+'\n};rootObject='+I('project')+';}\n')
info={'CFBundleDisplayName':'Yoru','CFBundleDevelopmentRegion':'en','CFBundleLocalizations':['en','ru'],'CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleName':'Yoru','CFBundlePackageType':'APPL','ShikimoriClientId':'$(SHIKI_CLIENT_ID)','ShikimoriClientSecret':'$(SHIKI_CLIENT_SECRET)','CFBundleShortVersionString':'2.3.12.1','CFBundleVersion':'48','YoruBuildDate':'$(YORU_BUILD_DATE)','LSRequiresIPhoneOS':True,'UILaunchScreen':{},'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'],'NSAppTransportSecurity':{'NSAllowsArbitraryLoadsForMedia':True,'NSAllowsLocalNetworking':True},'UIRequiresFullScreen':False,'NSLocalNetworkUsageDescription':'Yoru находит домашний сервер Yoru, чтобы синхронизировать историю просмотра.','NSBonjourServices':['_yoru-sync._tcp'],'NSSupportsLiveActivities':True,'UIBackgroundModes':['audio']}
info['NSCameraUsageDescription'] = 'Камера нужна, чтобы отсканировать QR-код входа в аккаунт Yoru на другом устройстве.'
(p/'NightAnime/Info.plist').write_bytes(plistlib.dumps(info))
widget={'CFBundleDisplayName':'Yoru','CFBundleDevelopmentRegion':'en','CFBundleLocalizations':['en','ru'],'CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleName':'YoruWidget','CFBundlePackageType':'XPC!','CFBundleShortVersionString':info['CFBundleShortVersionString'],'CFBundleVersion':info['CFBundleVersion'],'NSExtension':{'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'}}
(p/'YoruWidget/Info.plist').write_bytes(plistlib.dumps(widget))
