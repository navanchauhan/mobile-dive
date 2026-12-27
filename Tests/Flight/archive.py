"""Local inspection only. Never log device IDs, profile bytes or signing identities."""
import json,plistlib,subprocess,sys
from pathlib import Path
archive=Path(sys.argv[1])
apps=list((archive/'Products/Applications').glob('*.app'))
assert len(apps)==1 and apps[0].name=='MobileDive.app'
root=apps[0]
assert not list(root.rglob('*.xctest')) and not list(root.rglob('*.dmg'))
assert not list(root.rglob('*.app')) and not list(root.rglob('*.mobiledevicepairing'))
assert not [p for p in root.rglob('*') if 'luxtts' in p.name.lower()], 'GPL word list'
route=root/'PlugIns/MobileDiveRoute.appex'
widget=root/'PlugIns/DiveControls.appex'
controls=int(plistlib.loads((root/'Info.plist').read_bytes())['CFBundleVersion'])>=36
assert set(root.rglob('*.appex'))==({route,widget} if controls else {route})
group=plistlib.loads((root/'Info.plist').read_bytes()).get('DiveControlGroup')
def verify(b,identifier):
    def run(*args):
        return subprocess.check_output(args,stderr=subprocess.DEVNULL)
    run('codesign','--verify','--deep','--strict',b)
    i=plistlib.loads((b/'Info.plist').read_bytes())
    assert i['CFBundleIdentifier']==identifier
    assert ('NSCameraUsageDescription' in i)==(b==root)
    if int(i['CFBundleVersion'])>=6:
        assert i['UIDeviceFamily']==[1,2]
        assert not any(path.name in ('BuildManifest.plist', 'Image.dmg', 'DeveloperImage')
                       or path.suffix in ('.trustcache', '.cryptex_info', '.root_hash')
                       for path in b.rglob('*'))
        if b == root:
            if int(i['CFBundleVersion']) >= 34:
                for asset in ('KeyboardLayouts.json', 'Unicode-License.txt'):
                    assert (b/asset).read_bytes() == (Path(__file__).resolve().parents[2]/'iOS/App'/asset).read_bytes()
                assert len(json.loads((b/'KeyboardLayouts.json').read_bytes())) == 115
            if int(i['CFBundleVersion']) >= 33:
                assert i.get('UIUserInterfaceStyle', 'Automatic') == 'Automatic'
                fonts = {'AbrilFatface-Regular.ttf', 'EBGaramond.ttf', 'EBGaramond-Italic.ttf',
                         'Carlito-Regular.ttf', 'Carlito-Bold.ttf'}
                assert set(i['UIAppFonts']) == fonts
                for asset in fonts | {'abrilfatface-OFL.txt', 'ebgaramond-OFL.txt', 'carlito-OFL.txt'}:
                    assert (b/asset).read_bytes() == (Path(__file__).resolve().parents[2]/'iOS/App/Fonts'/asset).read_bytes()
            if 30 <= int(i['CFBundleVersion']) < 48:
                assert i['ITSAppUsesNonExemptEncryption'] is False
            elif int(i['CFBundleVersion']) >= 48:
                assert 'ITSAppUsesNonExemptEncryption' not in i
            assert i['UIRequiresFullScreen']
            assert i['UISupportedInterfaceOrientations']==['UIInterfaceOrientationPortrait']
            assert set(i['UISupportedInterfaceOrientations~ipad'])=={
                'UIInterfaceOrientation'+side for side in ('Portrait','PortraitUpsideDown','LandscapeLeft','LandscapeRight')}
            exe=(b/i['CFBundleExecutable']).read_bytes()
            assert b'https://gs.apple.com/TSS/controller?action=2' in exe
            assert b'raw.githubusercontent.com/doronz88/DeveloperDiskImage/' in exe
            assert b'--test-missing' not in exe and b'--test-signed-in' not in exe
            assert b'selfcheck.json' not in exe and b'Troubleshooting.md' in exe
            assert set(i['NSBonjourServices'])=={'_remotepairing-pairable-host._tcp','_remotepairing._tcp'}
            assert i['BGTaskSchedulerPermittedIdentifiers']==[identifier+'.pairing.*']
    live=b==root and int(i['CFBundleVersion'])>=3
    if live:
        assert i.get('NSMicrophoneUsageDescription')
        assert set(i['UIBackgroundModes'])=={'audio','screen-capture'}
        exe=(b/i['CFBundleExecutable']).read_bytes()
        assert b'local-probe.json' not in exe and b'flight-live.json' in exe
        assert not (root/'DeveloperImage').exists()
    else:
        assert 'NSMicrophoneUsageDescription' not in i
        assert 'UIBackgroundModes' not in i
    libs=run('otool','-L',b/i['CFBundleExecutable'])
    for library in [b'XCTest',b'XCUIAutomation']:
        assert library not in libs, library
    for library in [b'WebRTC.framework',b'ScreenCaptureKit.framework']:
        assert (library in libs)==live, library
    ent=plistlib.loads(run('codesign','-d','--entitlements','-','--xml',b))
    vpn='com.apple.developer.networking.networkextension'
    if b==widget:
        assert vpn not in ent
        assert i['NSExtension']['NSExtensionPointIdentifier']=='com.apple.widgetkit-extension'
        assert i['DiveControlGroup']==group==ent['application-identifier']
        assert set(ent.get('keychain-access-groups',[]))<={group}
    else:
        assert ent.get(vpn)==['packet-tunnel-provider']
    if b==root and controls:
        assert i['NSSupportsLiveActivities']
        assert i['DivePrivateGroup']==ent['application-identifier']
        assert group==ent['application-identifier']+'.Controls'
        # New items go to the first group, where the pairing and sign-in already are.
        assert ent['keychain-access-groups']==[ent['application-identifier'],group]
    assert not ent.get('com.apple.security.application-groups')
    profile=plistlib.loads(run('security','cms','-D','-i',b/'embedded.mobileprovision'))
    allowed=profile['Entitlements']['application-identifier']
    if b==widget and allowed.endswith('.*'):
        # Xcode can sign the widget with a wildcard profile. Its signed
        # identifier must still match the app's exact Keychain group above.
        assert ent['application-identifier'].startswith(allowed[:-1])
        assert ent['com.apple.developer.team-identifier']==profile['Entitlements']['com.apple.developer.team-identifier']
    else:
        assert ent['application-identifier']==allowed
    role={root:"voice and control" if live else "visible target",route:"local route",widget:"Control Center"}
    return dict(product=b.name,build=i['CFBundleVersion'],version=i['CFBundleShortVersionString'],
        developerProfile=bool(profile['Entitlements'].get('get-task-allow')),signature="valid",role=role[b])
bundle='dev.navan.mobiledive'
data=[verify(root,bundle),verify(route,bundle+'.route')]
if controls: data.append(verify(widget,bundle+'.Controls'))
assert all(p['build']==data[0]['build'] and p['version']==data[0]['version'] for p in data)
live=int(data[0]['build'])>=3
print(json.dumps({'products':data,'testBundleCount':0,'XCTest':False,'mic':live,'screenCapture':live,'mediaUpload':live},indent=2))
