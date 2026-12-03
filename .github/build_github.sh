# copy lc
wget https://github.com/LiveContainer/dylibify/releases/download/1.0/dylibify
chmod +x dylibify
brew install ldid

# move lc to working folder
mv "$archive_path.xcarchive/Products/Applications" Payload

# temporarily move sidestore support framrwork to tmp before zip
mkdir tmp
mv Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework ./tmp

zip -r "$scheme.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX"

mv ./tmp/SideStoreSupport.framework Payload/LiveContainer.app/Frameworks

# put sidestore related keys into Info.plist and settings bundle
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups array' ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups: string group.com.SideStore.SideStore' ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.kdt.livecontainer.sidestoreurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer.sidestorebackupurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :INIntentsSupported array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Title string Open SideStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" ./Payload/LiveContainer.app/Settings.bundle/Root.plist

# download SideStore
# duo v20: bundle our own zh-hans SideStore build (release zh-sidestore on this
# fork — the user's localized, sources-removed fork build with the launch-time
# source remnants fixed) instead of GameCase's build.
cd tmp
wget https://github.com/642223522/LiveContainer/releases/download/zh-sidestore/ZHSideStore.ipa
unzip ZHSideStore.ipa
cd ..

# SideStore
mv ./tmp/Payload/SideStore.app ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
# The bundled build is a standard SideStore.app whose binary is a plain
# executable; dylibify it. The check stays as a guard in case a pre-dylibified
# binary is ever bundled again.
if otool -hv ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore | grep -q DYLIB; then
  echo "SideStore binary already dylibified, skipping dylibify"
else
  ./dylibify ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore.dylib
  rm ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore
  mv ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore.dylib ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore
fi
ldid -S"" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/SideStore
cp ./.github/sidelc/LCAppInfo.plist ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/

# duo v23: bundle StikDebug (official release 3.2.2) as a builtin guest,
# staged the same way as the zh SideStore above: the unmodified official IPA
# is kept on this fork's "stikdebug" release; dylibify its executable,
# fake-sign it and drop in our LCAppInfo so LC treats it as a builtin app.
mkdir -p tmp/stik
cd tmp/stik
wget https://github.com/642223522/LiveContainer/releases/download/stikdebug/StikDebug.ipa
unzip -o StikDebug.ipa
cd ../..
mv ./tmp/stik/Payload/StikDebug.app ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework
if otool -hv ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug | grep -q DYLIB; then
  echo "StikDebug binary already dylibified, skipping dylibify"
else
  ./dylibify ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug.dylib
  rm ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
  mv ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug.dylib ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
fi
ldid -S"" ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
cp ./.github/sidelc/LCAppInfo-StikDebug.plist ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/LCAppInfo.plist

# duo v24: bundle the StikJIT + StikJITHeadless frameworks (lifted from
# the community Ultimate package, staged on this fork's "stikjit-frameworks"
# release) for the built-in headless JIT attach. Both binaries are already
# dylibs, so no dylibify -- just drop them into Frameworks and fake-sign.
mkdir -p tmp/stikjit
cd tmp/stikjit
wget https://github.com/642223522/LiveContainer/releases/download/stikjit-frameworks/StikJITFrameworks.zip
unzip -o StikJITFrameworks.zip
cd ../..
cp -r ./tmp/stikjit/StikJIT.framework ./Payload/LiveContainer.app/Frameworks/
cp -r ./tmp/stikjit/StikJITHeadless.framework ./Payload/LiveContainer.app/Frameworks/
ldid -S"" ./Payload/LiveContainer.app/Frameworks/StikJIT.framework/StikJIT
ldid -S"" ./Payload/LiveContainer.app/Frameworks/StikJITHeadless.framework/StikJITHeadless

# copy intents
cp ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Intents.intentdefinition ./Payload/LiveContainer.app/
cp ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/ViewApp.intentdefinition ./Payload/LiveContainer.app/
cp -r ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Metadata.appintents ./Payload/LiveContainer.app/Metadata.appintents
sed -i '' 's/9SideStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata
sed -i '' 's/9SideStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata

# AltWidgetExtension
mv ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/PlugIns/AltWidgetExtension.appex ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget"  ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable LiveWidgetExtension"  ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
mv ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/AltWidgetExtension ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# Sign
rm -r .zsign_cache
find payloadlc/Payload -type d -name "_CodeSignature" -exec rm -r {} +

ldid -S.github/sidelc/LiveWidgetExtension_adhoc.xml ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# package
zip -r "$scheme+SideStore.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX"