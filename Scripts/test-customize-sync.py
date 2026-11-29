#!/usr/bin/env python3
"""Execute actual Customize sync methods with isolated defaults and a deferred transport."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'Sources/Verba/Appearance.swift').read_text()
a=s.index('    private func scheduleSyncPush()');b=s.index('    /// Push the current color mode',a)
methods=s[a:b].replace('private func scheduleSyncPush','func scheduleSyncPush').replace('UserDefaults.standard','FixtureDefaults.shared')
code=r'''
import Foundation
final class FixtureDefaults {
 static let shared=FixtureDefaults();var values:[String:Double]=[:]
 func set(_ value:Double,forKey key:String){values[key]=value}
 func double(forKey key:String)->Double{values[key] ?? 0}
}
final class Settings {static let shared=Settings();var uid="A",proEmail="fixture@example.invalid"}
enum AuthToken{static var current:String?="token-A",revision=UUID()}
enum ConvexClient {
 static var pushes:[[String:Any]]=[],pulls:[(Data?)->Void]=[]
 static func authedArgs(_ values:[String:Any]=[:])->[String:Any]{values.merging(["uid":Settings.shared.uid]){_,new in new}}
 static func registerDevice(token:String?){}
 static func call(_ kind:String,_ path:String,_ args:[String:Any],completion:@escaping(Data?)->Void){
  if path=="settings:pull"{pulls.append(completion)}else{pushes.append(args);completion(nil)}
 }
 static func respond(_ value:String,updated:Double){
  let cb=pulls.removeFirst();cb(try! JSONSerialization.data(withJSONObject:["status":"success","value":["appr":value,"updated":updated]]))
 }
}
final class AppearanceProbe {
 var syncTask:DispatchWorkItem?,applied:[String]=[]
 func snapshotBlob()->String{"fixture-look"}
 func applyBlob(_ json:String){applied.append(json)}
''' + methods + r'''
}
func drain(_ seconds:Double=0.02){RunLoop.current.run(until:Date().addingTimeInterval(seconds))}
func switchAccount(_ uid:String){Settings.shared.uid=uid;AuthToken.current="token-"+uid;AuthToken.revision=UUID()}
let probe=AppearanceProbe()
probe.scheduleSyncPush();switchAccount("B");drain(1.7)
precondition(ConvexClient.pushes.isEmpty);print("PASS delayed appearance push cannot switch owner")
switchAccount("A");probe.syncFromCloud();switchAccount("B");ConvexClient.respond("A look",updated:100);drain()
precondition(probe.applied.isEmpty);print("PASS A response cannot apply under B")
switchAccount("A");probe.syncFromCloud();switchAccount("A");ConvexClient.respond("old A look",updated:100);drain()
precondition(probe.applied.isEmpty);print("PASS same-account reconnect rejects earlier generation")
probe.syncFromCloud();ConvexClient.respond("old remote",updated:100)
FixtureDefaults.shared.set(200,forKey:"verba.appr.syncUpdated");drain()
precondition(probe.applied.isEmpty);print("PASS local edit before UI callback wins over older pull")
probe.syncFromCloud();ConvexClient.respond("new remote",updated:300);drain()
precondition(probe.applied==["new remote"]);print("PASS newer current-account appearance applies")
probe.scheduleSyncPush();drain(1.7)
precondition(ConvexClient.pushes.count==1 && ConvexClient.pushes[0]["uid"] as? String=="A")
print("PASS current-account edit pushes captured credentials")
print("6 Customize sync scenarios passed; no native or cloud E2E claimed")
'''
with tempfile.TemporaryDirectory(prefix='verba-customize-') as d:
 p=Path(d);(p/'test.swift').write_text(code)
 subprocess.run(['swiftc','-swift-version','5',str(p/'test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
