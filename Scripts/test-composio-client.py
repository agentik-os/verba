#!/usr/bin/env python3
"""Execute current Swift lifecycle/schema methods with fake HTTP/browser/defaults.
No native UI, provider, real credentials, user defaults, or installation. Timers compressed
only for deterministic timeout/cancellation fixtures; this is not native OAuth E2E.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'Sources/Verba/ComposioClient.swift').read_text()
def between(a,b):
 i=s.index(a);return s[i:s.index(b,i)]
methods='\n'.join([
 between('    func accounts(for toolkit:', '    /// The toolkit set'),
 between('    @MainActor\n    func resetForAccountChange()', '    /// True when the toolkit'),
 between('    func cancelConnect(', '    /// A tool slug'),
 between('    private static func rank(', '    // MARK: Refresh'),
 between('    func connect(toolkitSlug:', '    /// The credential fields'),
 between('    private func retyped(', '    /// A non-empty error string'),
]).replace('2_000_000_000','1_000_000').replace('addingTimeInterval(90)','addingTimeInterval(0.04)').replace('private func applyConnections','func applyConnections')
transport=between('    private static func request(', '\n}').replace('private static func request','static func request')
swift=r'''
import Foundation
import CoreFoundation
func L(_ s: String) -> String { s }
enum ComposioError: Error { case browserFailed, badResponse, notSignedIn, http(Int,String), toolFailed(String,String) }
struct ComposioConnectedAccount: Equatable { let id:String; let toolkit:String; let status:String; let label:String }
@MainActor final class Settings { static let shared=Settings(); var uid="fixture-user-A" }
@MainActor final class UserDefaults {
 static let standard=UserDefaults(); var entries:[String:[String:String]]=[:]
 func set(_ value:[String:String], forKey key:String) { entries[key]=value }
 func dictionary(forKey key:String)->[String:Any]? { entries[key] }
}
@MainActor final class NSWorkspace { static let shared=NSWorkspace(); var opened:[String]=[]
 func open(_ url:URL)->Bool { opened.append(url.absoluteString);return true }
}
@MainActor enum AuthToken { static var current:String?="token-A"; static var revision=UUID() }
@MainActor final class URLSession {
 static let shared=URLSession(); var count=0;var header:String?;var onResponse:(()->Void)?
 func data(for request:URLRequest) async throws -> (Data,URLResponse) {
   count+=1;header=request.value(forHTTPHeaderField:"Authorization");onResponse?()
   return (Data(#"{"ok":true}"#.utf8), HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
 }
}
enum Flag { case connectedApp }
@MainActor final class Gamification { static let shared=Gamification();func flag(_ f:Flag){} }
@MainActor final class ProbeStore {
 var connectedAccounts:[ComposioConnectedAccount]=[]
 var selectedConnectionIds:[String:String]=[:]
 var accountSelectionSupported=false, didLoadConnections=false
 var selectionOwner="", lastError:String?
 var accountEpoch=0, toolsSyncGeneration=0, connectionsGeneration=0
 var connections:[String:String]=[:], pending:Set<String>=[], toolsToolkits:Set<String>=[]
 var connectedTools:[String]=[], toolSchemas:[String:[String:Any]]=[:]
 var connectTasks:[String:Task<Void,Never>]=[:],connectAttempts:[String:UUID]=[:],pendingAccountIds:[String:String]=[:]
 static var handler:((String,String)->[String:Any])?
 static var waiting:CheckedContinuation<[String:Any],Error>?
 static var suspend=false
 static func request(_ method:String,_ path:String,body:[String:Any]?=nil,timeout:TimeInterval=120) async throws->[String:Any] {
   if suspend { return try await withCheckedThrowingContinuation { waiting=$0 } }
   return handler!(method,path)
 }
 func syncTools(active:[String],force:Bool=false) async throws {}
 static func activeToolkits(_ map:[String:String])->[String] { Array(map.keys) }
'''+methods+r'''
}
@MainActor final class TransportProbe { static let base="https://example.invalid"
'''+transport+r'''
}
@main struct Main {
 @MainActor static func settle(_ condition:()->Bool) async { for _ in 0..<50000 { if condition(){return}; await Task.yield() }; fatalError("Fixture did not settle") }
 @MainActor static func payload(_ newStatus:String)->[String:Any] { ["accountSelectionSupported":true,"connections":[
 ["id":"personal","toolkit":"GMAIL","status":"ACTIVE","label":"Personal"],
 ["id":"work","toolkit":"GMAIL","status":newStatus,"label":"Work"]]] }
 @MainActor static func main() async throws {
  let canceled=ProbeStore();ProbeStore.suspend=true
  canceled.connect(toolkitSlug:"GMAIL");await settle { ProbeStore.waiting != nil }
  canceled.cancelConnect("GMAIL");ProbeStore.waiting!.resume(returning:["id":"work","redirectUrl":"https://example.invalid/oauth"]);ProbeStore.waiting=nil
  for _ in 0..<100 { await Task.yield() }
  precondition(NSWorkspace.shared.opened.isEmpty && canceled.pending.isEmpty)
  print("PASS cancel before HTTP response prevents browser opening")

  let switched=ProbeStore();switched.connect(toolkitSlug:"GMAIL");await settle { ProbeStore.waiting != nil }
  switched.resetForAccountChange();ProbeStore.waiting!.resume(returning:["id":"work","status":"ACTIVE"]);ProbeStore.waiting=nil
  for _ in 0..<100 { await Task.yield() }
  precondition(switched.connections.isEmpty && switched.connectedAccounts.isEmpty && NSWorkspace.shared.opened.isEmpty)
  print("PASS account reset rejects late connect success")

  ProbeStore.suspend=false;var polls=0
  ProbeStore.handler={ method,_ in if method=="POST" { return ["id":"work","redirectUrl":"https://example.invalid/oauth"] };polls+=1;return payload(polls==1 ? "INITIATED":"ACTIVE") }
  let exact=ProbeStore();exact.connect(toolkitSlug:"GMAIL");await settle { exact.pending.isEmpty }
  precondition(polls==2 && exact.selectedConnectionIds["GMAIL"]=="work" && exact.lastError==nil)
  print("PASS poll waits for exact new ID despite another ACTIVE account")

  ProbeStore.handler={ method,_ in method=="POST" ? ["id":"work","redirectUrl":"https://example.invalid/oauth"]:payload("FAILED") }
  let denied=ProbeStore();denied.connect(toolkitSlug:"GMAIL");await settle { denied.pending.isEmpty }
  precondition(denied.lastError != nil && denied.selectedConnectionIds["GMAIL"]=="personal")
  print("PASS refusal resets pending and preserves existing account")

  ProbeStore.handler={ method,_ in method=="POST" ? ["id":"work"]:payload("INITIATED") }
  let timed=ProbeStore();timed.connect(toolkitSlug:"GMAIL");await settle { timed.pending.isEmpty }
  precondition(timed.lastError != nil)
  print("PASS abandoned OAuth reaches deadline and restores controls (compressed clock)")

  let reopened=ProbeStore();try reopened.applyConnections(payload("ACTIVE"));precondition(reopened.selectedConnectionIds["GMAIL"]=="personal")
  reopened.selectAccount(toolkit:"GMAIL",id:"work")
  let reloaded=ProbeStore();try reloaded.applyConnections(payload("ACTIVE"));precondition(reloaded.selectedConnectionIds["GMAIL"]=="work")
  Settings.shared.uid="fixture-user-B";try reloaded.applyConnections(payload("ACTIVE"));precondition(reloaded.selectedConnectionIds.isEmpty)
  try reloaded.applyConnections(["connections":[["id":"legacy","toolkit":"GMAIL","status":"ACTIVE"]]])
  precondition(!reloaded.accountSelectionSupported && reloaded.selectedConnectionIds.isEmpty)
  print("PASS selected ID persists per uid; legacy relay cannot claim bindings")

  let schema:[String:Any]=["type":"object","required":["count","rows"],"additionalProperties":false,"properties":[
    "count":["type":"integer"],"rows":["type":"array","items":["type":"object","required":["role"],"properties":["role":["type":"string","enum":["user"]]]]],"optional":["type":["string","null"]]]]
  for json in [#"{"count":true,"rows":[]}"#,#"{"count":1.5,"rows":[]}"#,#"{"count":null,"rows":[]}"#,#"{"count":1,"rows":[{}]}"#,#"{"count":1,"rows":[{"role":"admin"}]}"#,#"{"count":1,"rows":["x"]}"#,#"{"count":1,"rows":[],"extra":3}"#] {
    let obj=try JSONSerialization.jsonObject(with:Data(json.utf8));precondition(!ProbeStore.matchesSchema(obj,schema:schema))
  }
  let good=try JSONSerialization.jsonObject(with:Data(#"{"count":1,"rows":[{"role":"user"}],"optional":null}"#.utf8));precondition(ProbeStore.matchesSchema(good,schema:schema))
  let normalized=ProbeStore();normalized.toolSchemas["FIXTURE_SEND"]=schema
  let args=try normalized.normalizedArguments(["count":"2","rows":#"[{"role":"user"}]"#],tool:"FIXTURE_SEND")
  precondition(args["count"] as? Int == 2 && (args["rows"] as? [[String:String]])?.first?["role"] == "user")
  print("PASS schema validation/coercion distinguishes numbers and booleans, nested arrays, null, enum")
  let revision=AuthToken.revision
  do { _=try await TransportProbe.request("POST","/execute",expectedToken:"token-B",expectedRevision:revision);fatalError("Changed token accepted") } catch is CancellationError {}
  do { _=try await TransportProbe.request("POST","/execute",expectedToken:"token-A",expectedRevision:UUID());fatalError("Changed revision accepted") } catch is CancellationError {}
  precondition(URLSession.shared.count==0)
  _=try await TransportProbe.request("POST","/execute",expectedToken:"token-A",expectedRevision:revision)
  precondition(URLSession.shared.count==1 && URLSession.shared.header=="Bearer token-A")
  URLSession.shared.onResponse={AuthToken.revision=UUID()}
  do { _=try await TransportProbe.request("POST","/execute",expectedToken:"token-A",expectedRevision:revision);fatalError("ABA response accepted") } catch is CancellationError {}
  precondition(URLSession.shared.count==2)
  print("PASS exact token/revision checked before send and response; same-token ABA rejected")
  print("Swift Composio: 8 fixture groups passed; actual source methods, simulated IO, not native E2E")
 }
}
'''
with tempfile.TemporaryDirectory(prefix='verba-composio-tests-') as d:
 p=Path(d);(p/'probe.swift').write_text(swift)
 subprocess.run(['swiftc','-parse-as-library','-swift-version','5',str(p/'probe.swift'),'-o',str(p/'probe')],check=True)
 subprocess.run([str(p/'probe')],check=True)
