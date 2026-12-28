import Foundation
import CoreGraphics
import CoreText
import zlib

@main struct SessionChecks {
    static func sample(_ lines: [(String, CGFloat)], light: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: 704, height: 1536, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: light ? 0.98:0.04,alpha:1))
        context.fill(CGRect(x: 0,y: 0,width:704,height:1536))
        let attrs = [kCTFontAttributeName: CTFontCreateWithName("Helvetica" as CFString, 34, nil),
                     kCTForegroundColorAttributeName: CGColor(gray:light ? 0.03:0.99,alpha:1)] as CFDictionary
        for (line, y) in lines {
            let text = CFAttributedStringCreate(nil,line as CFString,attrs)!
            let result = CTLineCreateWithAttributedString(text)
            context.textPosition = CGPoint(x:352 - CTLineGetTypographicBounds(result,nil,nil,nil)/2,y:1536*(1-y)-12)
            CTLineDraw(result,context)
        }
        return context.makeImage()!
    }
    /// A dropped call hands its tasks and notes to the next one.
    static func checkMemory() {
        func update(_ id:String,_ base:Int,_ more:[String:Any])->[String:Any] {
            ["update_id":id,"base_revision":base,"next_task_id":2].merging(more){$1}
        }
        func reply(_ memory:CallMemory,_ message:[String:Any])->[String:Any]? {
            if case .message(let body)=memory.take(message) {return body}
            return nil
        }
        func pages(_ memory:CallMemory,_ page:Int=0)->[Data]? {
            if case .pages(let data)=memory.take(["type":"memory.history.request","origin_revision":7,"page_index":page,"stream":"gzip-binary-v1"]) {return data}
            return nil
        }
        let memory=CallMemory()
        precondition(((memory.offer()["history"] as! [String:Any])["remaining_items"] as! Int)==0 && memory.empty)
        let notes=(0..<3000).map{["id":"n\($0)","created":Double($0),"ciphertext":UUID().uuidString+UUID().uuidString] as [String:Any]}
        let first=update("a",0,["upsert_tasks":[["id":1,"state":"active","request":"Tap C"]],"upsert_items":notes])
        for _ in 0..<2 {
            let ack=reply(memory,["type":"memory.update","update":first])!
            precondition(ack["update_id"] as? String=="a" && ack["revision"] as? Int==1 && ack["outcome"] as? String=="committed")
        }
        // A long one comes in parts, in any order.
        let long=try! JSONSerialization.data(withJSONObject:update("b",1,["delete_item_ids":["n2999"],"upsert_items":[["id":"n0","created":9000.0]]]))
        func part(_ index:Int,_ data:Data)->[String:Any] {
            ["type":"memory.update","chunk":["update_id":"b","index":index,"count":2,"data":data.base64EncodedString()]]
        }
        precondition(reply(memory,part(1,long.suffix(20)))==nil && reply(memory,part(0,long.dropLast(20)))?["revision"] as? Int==2)
        let next=memory.offer(),state=next["state_snapshot"] as! [String:Any]
        precondition((state["tasks"] as! [[String:Any]]).first?["state"] as? String=="active")
        precondition(state["last_update_id"] as? String=="b" && state["revision"] as? Int==2 && state["next_task_id"] as? Int==2)
        precondition((next["history"] as! [String:Any])["remaining_items"] as? Int==2999)
        // Pages carry their place and add up to every note, newest first.
        let frames=pages(memory)!
        var whole=[Int:Data](),order=[[String:Any]]()
        for frame in frames {
            func number(_ from:Int,_ count:Int)->Int {frame[from..<from+count].reduce(0){$0<<8|Int($1)}}
            precondition(number(0,8)==7 && number(16,4)<number(20,4) && frame.count<=24+(32<<10))
            whole[number(8,8),default:Data()]+=frame.dropFirst(24)
        }
        for page in whole.keys.sorted() {order+=try! JSONSerialization.jsonObject(with:unzip(whole[page]!)) as! [[String:Any]]}
        precondition(whole.count>1 && frames.count>whole.count && order.count==2999)
        precondition(order[0]["id"] as? String=="n0" && order[1]["id"] as? String=="n2998" && order.last?["id"] as? String=="n1")
        precondition(pages(memory,1)==nil && reply(memory,["type":"computer.commands"])==nil)
        precondition(reply(memory,["type":"memory.attachment.request","attachment_id":"x"])?["attachment_id"] as? String=="x")
        precondition(CallMemory.concerns(Data(#"{"type":"memory.update"}"#.utf8)) && !CallMemory.concerns(Data(#"{"type":"error","text":"\"memory."}"#.utf8)))
        print("Passed a dropped call's tasks and notes")
    }
    static func unzip(_ data:Data)->Data {
        var z=z_stream(),input=[UInt8](data),out=[UInt8](repeating:0,count:4<<20)
        precondition(inflateInit2_(&z,31,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK)
        defer {inflateEnd(&z)}
        return input.withUnsafeMutableBufferPointer { source in
            out.withUnsafeMutableBufferPointer { target in
                z.next_in=source.baseAddress;z.avail_in=uInt(source.count)
                z.next_out=target.baseAddress;z.avail_out=uInt(target.count)
                precondition(inflate(&z,Z_FINISH)==Z_STREAM_END)
                return Data(target.prefix(Int(z.total_out)))
            }
        }
    }
    static func main() async throws {
        try await checkStartupSignals()
        try await checkListenerGate()
        var recovery=ControlRecovery()
        precondition(recovery.step(at:2,lastValid:0) == .poll && !recovery.paused)
        // A slow lookup alone never pauses input. Replacing the connection does.
        precondition(recovery.step(at:3,lastValid:0) == .reopenContext && !recovery.paused)
        precondition(recovery.step(at:4,lastValid:0) == .poll && !recovery.paused)
        precondition(recovery.step(at:5,lastValid:0) == .reopenContext && !recovery.paused)
        precondition(recovery.step(at:10,lastValid:0) == .replaceDriver && recovery.paused)
        recovery.restored()
        precondition(!recovery.paused && recovery.step(at:11,lastValid:10) == .poll)
        // Another app takes the microphone. Ask for it back, not too often,
        // and only give up after a while.
        var mic=MicWatch()
        precondition(mic.step(at:10,lastAudio:9.5) == .fine && mic.step(at:10.8,lastAudio:9.5) == .reclaim)
        precondition(mic.step(at:11.1,lastAudio:9.5) == .fine && mic.step(at:12.4,lastAudio:9.5) == .reclaim)
        precondition(mic.step(at:12.6,lastAudio:12.5) == .fine && mic.step(at:14,lastAudio:12.5) == .reclaim)
        precondition(mic.step(at:32,lastAudio:12.5) == .reclaim && mic.step(at:33,lastAudio:12.5) == .lost)
        var link=LinkWatch()
        precondition(!link.lost(at:1,down:true,dead:false) && !link.lost(at:5,down:true,dead:false))
        precondition(!link.lost(at:7,down:false,dead:false) && !link.lost(at:8,down:true,dead:false))
        precondition(link.lost(at:13.1,down:true,dead:false) && link.lost(at:14,down:false,dead:true))
        precondition(!HeldPicture.due(at:15,last:1) && HeldPicture.due(at:17,last:1))
        checkMemory()
        let fixture = sample([("apple.com",0.08),("MacBook Pro",0.14),("Buy",0.18),
                              ("Learn more",0.38),("Search or enter website",0.86)],light:true)
        try await paceChecks(fixture)
        try await ReturnChecks.run(fixture)
        let test = TestSession()
        test.frame=fixture
        precondition(ScreenFrame.hasContrast(fixture))
        test.perform = { gesture in try await test.deliver(gesture,id:test.ticket) }
        test.onError = {_ in test.ended = true}
        func command(_ id:String, _ body:[String:Any])->[String:Any] {
            ["op":"ready","command_id":id,"command":body]
        }
        let click:[String:Any]=["type":"computer.click","x":360,"y":230]
        let enter:[String:Any]=["type":"computer.press","key":"enter"]
        func send(_ updates:[[String:Any]],_ expected:[String]) async throws {
            test.channel?.messages.removeAll()
            try await test.message(["type":"computer.commands","updates":updates])
            let got=await test.drained(expected.count)
            precondition(got==expected && !test.ended,"\(got)")
        }
        // A long text goes in pieces, and stops when the view changes under it.
        for cut in [false, true] {
            let long=TestSession()
            long.present()
            var pieces=[Gesture]()
            long.perform={pieces.append($0);if cut {long.fence()};return true}
            let words=String(repeating:"dive ",count:60)
            try await long.message(["type":"computer.commands","updates":[command("long",["type":"computer.text","text":words])]])
            precondition(long.receipts["long"]?["status"] as? String==(cut ? "failed":"succeeded"))
            precondition(pieces.count==(cut ? 1:3))
            // A repeated command ID must not retype even a partially delivered prefix.
            long.present()
            try await long.message(["type":"computer.commands","updates":[command("long",["type":"computer.text","text":words])]])
            precondition(pieces.count==(cut ? 1:3))
        }
        // A move changes only the virtual cursor. If it fails, the next
        // click needs its own coordinates and a recent frame.
        for (stale, explicit, refresh) in [(false,true,false), (false,false,false),
                                           (true,true,false), (true,true,true)] {
            let point=TestSession()
            point.present()
            var hits=0
            point.perform={_ in hits+=1;return true}
            let seed=command("seed",["type":"computer.move","x":100,"y":200])
            try await point.message(["type":"computer.commands","updates":[seed]])
            precondition(point.cursor.point != nil)
            if stale {point.sentAt=point.now-3}
            let move=command("move",["type":"computer.move","x":stale ? 200:9000,"y":300])
            let tap=command("tap",explicit ? click:["type":"computer.click"])
            if refresh {
                try await point.message(["type":"computer.commands","updates":[move]])
                point.present()
                try await point.message(["type":"computer.commands","updates":[tap]])
            } else {
                try await point.message(["type":"computer.commands","updates":[move,tap]])
            }
            let allowed=explicit && (!stale || refresh)
            precondition(point.receipts["move"]?["status"] as? String=="failed")
            precondition(point.receipts["tap"]?["status"] as? String==(allowed ? "succeeded":"failed"))
            precondition(hits==(allowed ? 1:0))
        }
        // A long press is one finger that stays down, sent once.
        let press=TestSession()
        press.frame=fixture
        press.present()
        press.perform={try await press.deliver($0,id:press.ticket)}
        try await press.message(["type":"computer.commands","updates":[
            command("down",["type":"computer.hold","x":360,"y":640]),command("up",["type":"computer.release"])]])
        precondition(press.receipts["up"]?["status"] as? String=="succeeded" && press.driver!.attempts==1)
        precondition(press.taps==1 && press.latencies.isEmpty && press.confirmed==1)
        // Keep the existing failure fence for typing, interrupted drags and replays.
        let bad=command("bad",["type":"computer.move","x":9000,"y":300])
        let hold=command("hold",["type":"computer.hold","from":["x":100,"y":200]])
        let type=command("type",["type":"computer.text","text":"test"])
        let tap=command("tap",click)
        for batch in [[bad,type],[hold,bad,tap],[bad,command("bad",click),type],
                      [bad,command("partial",["type":"computer.click","x":360])],
                      [bad,command("relative",["type":"computer.click","x":["relative":2],"y":230])]] {
            let point=TestSession()
            point.present()
            point.perform={_ in preconditionFailure("unexpected input")}
            try await point.message(["type":"computer.commands","updates":batch])
            precondition(point.receipts["bad"]?["status"] as? String=="failed")
            precondition(point.sentAt==0 && point.cursor.point==nil)
        }
        print("Passed rejected moves, absolute clicks, missing coordinates and stale frames")
        test.present()
        try await send([
            command("address",["type":"computer.click","x":360,"y":1100])
        ],["succeeded"])
        test.present()
        try await send([
            command("url",["type":"computer.text","text":"apple.com"]),
            command("go",enter)
        ],["succeeded","succeeded"])
        test.present()
        try await send([command("scroll",["type":"computer.scroll","dy":-120])],["succeeded"])
        test.present()
        try await send([
            command("product",click)
        ],["succeeded"])
        precondition(test.events==5 && test.taps==2 && test.settled==1 && test.confirmed==4)
        let driver=test.driver!
        precondition(driver.reads==0)
        // Scrolling invalidates older scrolls and taps, even within one app.
        let scroll:[String:Any]=["type":"computer.scroll","dy":-8]
        test.present()
        try await send([command("down1",scroll),command("down2",scroll),command("stale",click)],["succeeded","failed","failed"])
        test.present()
        try await send([command("freshScroll",scroll)],["succeeded"])
        precondition(test.events==7)
        test.present()
        driver.attempts=5;test.events=5
        for (n,mode) in [TestDriver.Outcome.changed,.uncertain].enumerated() {
            test.present()
            driver.result=mode
            try await send([command("fail\(n)",click),command("dependent\(n)",enter)],["failed","failed"])
            test.present()
            driver.result = .sent
            try await send([command("fail\(n)",click),command("new\(n)",click)],["failed","succeeded"])
        }
        precondition(test.events==7 && driver.attempts==9)
        try await test.message(["type":"computer.safety.started"])
        try await send([command("during",click)],["failed"])
        try await test.message(["type":"computer.safety.finished","outcome":"blocked"])
        test.present()
        try await send([command("confirm",["type":"computer.confirm"]),command("after-confirm",click)],["failed","failed"])
        test.present()
        try await send([command("after",click)],["succeeded"])
        test.present()
        test.frame=sample([])
        try await send([command("blank",click)],["failed"])
        test.frame=fixture
        test.present()
        try await send([command("retry",click)],["succeeded"])
        precondition(test.events==9 && driver.attempts==11)
        test.present()
        try await send([command("toolbar",["type":"computer.click","x":360,"y":1240]),command("siteMenu",["type":"computer.click","x":676,"y":71])],["succeeded","failed"])
        test.present()
        try await send([command("freshMenu",click)],["succeeded"])
        precondition(test.events==11)
        test.present()
        try await send([command("outside",["type":"computer.click","x":721,"y":120])],["failed"])
        precondition(test.counters["fail-click-bounds"]==1 && test.counters["blocked"]==1)
        precondition(test.counters["fail-click-delivery"]==3 && test.counters["fail-click-checking"]==1)
        test.present()
        // A switch needs no lookup and starts a new view at its first frame.
        let home:[String:Any]=["type":"computer.press","key":"home"]
        let old=test.revision
        try await send([command("home",home),command("early",click)],["succeeded","failed"])
        precondition(test.lastApp.destination == .home)
        precondition(driver.reads==0 && test.revision==old+1 && test.arriving>test.now && test.sentAt==0)
        test.pump()
        try await send([command("landed",click)],["succeeded"])
        // A timeout cannot promote an old capture, even on Home.
        test.lastFrameAt=test.now
        test.present()
        let began=test.now
        try await send([command("again",home)],["succeeded"])
        precondition((0.4..<1).contains(test.now-began) && !test.scene.shown)
        test.pump()
        precondition(!test.scene.shown)
        test.lastFrameAt=test.now
        test.pump()
        precondition(test.scene.shown)
        try await send([command("same",click)],["succeeded"])
        // The monitor sees an app open after the model already has its frame.
        let seen=test.now
        test.sent=[(seen-0.5,seen-0.45),(seen-0.2,seen-0.15)]
        test.sentAt=seen-0.15
        test.revision+=1
        test.changeView(test.revision,after:seen-0.3)
        precondition(test.scene.visibleSince==seen-0.15 && test.sentAt==seen-0.15 && test.fenceAt<=seen)
        try await send([command("open",click)],["succeeded"])
        // Without one, nothing is allowed until the next frame.
        test.revision+=1
        test.changeView(test.revision,after:test.now)
        try await send([command("blind",click)],["failed"])
        var still=FreshView()
        still.still(now:1)
        precondition(!still.shown)
        still.update(1,after:5)
        still.presented(1,captured:4,now:6)
        precondition(!still.shown)
        still.still(now:7)
        precondition(still.shown && still.admits(7.1) && !still.admits(6.9))
        try await errors()
        try await questions(fixture)
        try await pinches(fixture)
        try await continuity(fixture)
        try await longRun(fixture)
        try await test.message(["type":"session.closed"])
        precondition(test.ended && test.fault==nil)
        print("Apple product fixture, taps, Return, swipe, failed actions, stale batch, deduplication, refusal, confirmation, follow-up and close passed")
    }
}

extension SessionChecks {
    static func pinches(_ frame:CGImage) async throws {
        let s=TestSession()
        s.frame=frame
        s.perform={ [unowned s] gesture in try await s.deliver(gesture,id:s.ticket) }
        let driver=s.driver!
        func zoom(_ name:String)->[String:Any] { ["type":"computer.text","text":"[[skydive:zoom:\(name)]]"] }
        let spread=zoom("in:360:640"),squeeze=zoom("out:180:640")
        func send(_ steps:[(String,[String:Any])],_ expected:[String]) async throws {
            s.channel?.messages.removeAll()
            let updates=steps.map{["op":"ready","command_id":$0.0,"command":$0.1] as [String:Any]}
            try await s.message(["type":"computer.commands","updates":updates])
            let got=await s.drained(steps.count)
            precondition(got==expected)
        }
        s.present()
        try await send([("phone",spread)],["failed"])
        s.cursor=PilotCursor(width:720,height:1280,allowsPinch:true)
        for (i,invalid) in ["in:-1:1","in:720:1","in:1:1280","in:1.5:1","in:1:NaN","in::10","out:1:2:3","tap:360:640"].enumerated() {
            s.present()
            try await send([("bad\(i)",zoom(invalid))],["failed"])
        }
        s.present()
        try await send([("click",click),("mixed",spread)],["failed","failed"])
        s.present()
        try await send([("mixed2",spread),("click2",click)],["failed","failed"])
        precondition(driver.attempts==0)
        s.present()
        try await send([("in",spread)],["succeeded"])
        precondition(driver.last == .pinch(0.5,0.5,.zoomIn) && s.settled==1 && s.sentAt==0)
        try await send([("in",spread)],["succeeded"])
        try await send([("old",click)],["failed"])
        precondition(driver.attempts==1)
        s.present()
        try await send([("out",squeeze)],["succeeded"])
        precondition(driver.last == .pinch(0.25,0.5,.zoomOut) && driver.attempts==2 && s.taps==0)
        s.present()
        try await send([("fresh",click)],["succeeded"])
        precondition(s.taps==1 && driver.attempts==3)
        let hold = ["type":"computer.text","text":"[[skydive:hold:360:640]]"]
        s.present()
        try await send([("combined",hold),("after",click)],["failed","failed"])
        s.present()
        try await send([("hold",hold)],["succeeded"])
        try await send([("hold",hold)],["succeeded"])
        try await send([("staleHold",click)],["failed"])
        precondition(driver.last == .hold(0.5,0.5) && driver.attempts==4 && s.sentAt==0)
        print("Passed iPad long press and pinch delivery, iPhone refusal, bounds, mixed batches, duplicate suppression and fresh-frame checks")
    }
    static let click:[String:Any]=["type":"computer.click","x":360,"y":230]
    static func ready(_ ids:[String])->[String:Any] {
        ["type":"computer.commands","updates":ids.map{["op":"ready","command_id":$0,"command":click] as [String:Any]}]
    }
    static func failure(_ body:()async throws->Void)async->FlightFault? {
        do {try await body();return nil} catch {return error as? FlightFault}
    }
    static func errors() async throws {
        func said(_ code:String,_ text:String="")->[String:Any] {["type":"error","error":["code":code,"message":text]]}
        // Before Skydive opens the session an error means it was refused.
        let refused=TestSession()
        var fault=await failure{try await refused.message(said("invalid_session","Unsupported field in session.computer."))}
        precondition(fault?.code==75 && fault?.trace=="invalid_session setup")
        // A declined call names the account, the limit or the app.
        let forbidden=Data(#"{"error":{"message":"Forbidden","type":"invalid_request_error","code":"forbidden"}}"#.utf8)
        precondition(FlightFault.declined(403,forbidden).code==76 && FlightFault.declined(403,forbidden).trace=="HTTP 403 forbidden access")
        precondition(FlightFault.declined(429,Data()).trace=="HTTP 429 unnamed usage" && FlightFault.declined(400,Data()).trace=="HTTP 400 unnamed setup")
        precondition(FlightFault.declined(503,Data("busy".utf8)).code==73)
        // An app too busy to answer holds up taps, but never the way out of it.
        let busy=TestSession()
        busy.frame=sample([("apple.com",0.08)],light:true)
        busy.present();busy.repairing=true
        let held=try await busy.deliver(.tap(0.5,0.5),id:busy.ticket), left=try await busy.deliver(.home,id:busy.ticket)
        precondition(!held && left)
        // After that it turns down one message. The call goes on.
        let test=TestSession()
        test.frame=sample([("apple.com",0.08)],light:true)
        test.perform={try await test.deliver($0,id:test.ticket)}
        test.onError={test.ended=true;test.fault=$0}
        test.onTrouble={test.notes.append($0)}
        try await test.message(["type":"session.created","session":["id":"x"]])
        for (n,text) in ["Too many desktop commands are awaiting results","Wait for outstanding input acknowledgments",
                         "Expected a valid computer-profile event","private words"].enumerated() {
            try await test.message(said("limit_exceeded",text))
            precondition(!test.ended && test.sentAt==0)
            test.present()
            test.channel?.messages.removeAll()
            try await test.message(ready(["after\(n)"]))
            let got=await test.drained(1)
            precondition(got==["succeeded"])
        }
        precondition(test.notes==["limit_exceeded backlog","limit_exceeded unacknowledged","limit_exceeded rejected","limit_exceeded other"])
        precondition(test.errors==4 && test.strikes==0 && test.counters["error-backlog"]==1)
        // Text and odd codes never reach the report.
        precondition(ServiceTrouble(said("My Secret","typed words")).note=="unnamed other")
        precondition(ServiceTrouble(["type":"error","code":"server_error"]).note=="server_error other")
        precondition(ServiceTrouble(["type":"error","error":"awaiting results"]).note=="unnamed backlog")
        // A close right after an error gives it as the reason.
        try await test.message(said("server_error"))
        try await test.message(["type":"closed","reason":"server_closed"])
        precondition(test.ended && test.fault?.trace=="server_error other" && test.notes.last=="closed server_closed")
        // So does a channel that closes while results are still leaving.
        let cut=TestSession();cut.accepted=true
        try await cut.message(said("server_error"))
        cut.channel=nil
        fault=await failure{try await cut.message(ready(["cut"]))}
        precondition(fault?.code==75)
        let dropped=TestSession()
        dropped.channel=nil
        fault=await failure{try await dropped.message(ready(["cut"]))}
        precondition(fault?.code==73)
        // Errors that can't get better end the call, and so does a dozen in a row.
        for code in ["usage_limit_reached","session_expired"] {
            let over=TestSession();over.accepted=true
            fault=await failure{try await over.message(said(code))}
            precondition(fault?.code==75)
        }
        let stuck=TestSession();stuck.accepted=true
        for _ in 0..<11 {try await stuck.message(said("server_error"))}
        fault=await failure{try await stuck.message(said("server_error"))}
        precondition(fault?.trace=="server_error other")
    }
    /// Only the owner says yes, and a question never ends the call.
    static func questions(_ frame:CGImage) async throws {
        let test=TestSession()
        test.frame=frame
        test.perform={try await test.deliver($0,id:test.ticket)}
        test.onHangup={test.hungUp+=1}
        test.onStep={if $0 == .review {test.reviews+=1}}
        func run(_ id:String,_ body:[String:Any],_ more:[[String:Any]]=[]) async throws->[String] {
            test.present()
            test.channel?.messages.removeAll()
            try await test.message(["type":"computer.commands","updates":[["op":"ready","command_id":id,"command":body] as [String:Any]]+more])
            return await test.drained(1+more.count)
        }
        func after(_ seconds:Double,_ act:@escaping ()->Void) {
            Task {try? await Task.sleep(for:.seconds(seconds));act()}
        }
        let pay:[String:Any]=["type":"computer.confirm","title":"Pay 12.40 at Corner Cafe","description":"With the saved card"]
        // Nowhere to ask means no.
        var got=try await run("nobody",pay)
        precondition(got==["failed"] && test.hungUp==0)
        var shown=[OwnerAsk](),closed=0
        test.onAsked={_ in closed+=1}
        test.onAsk={shown.append($0);let id=$0.id;after(0.15){test.answer(UUID(),true);test.answer(id,true);test.answer(id,false)};return true}
        let driver=test.driver!
        let before=driver.attempts
        got=try await run("yes",pay)
        precondition(got==["succeeded"] && shown.last?.text=="Pay 12.40 at Corner Cafe. With the saved card" && closed==1)
        precondition(driver.attempts==before && test.asked==nil,"nothing runs while a question waits")
        test.onAsk={let id=$0.id;after(0.1){test.answer(id,false)};return true}
        got=try await run("no",pay)
        precondition(got==["failed"])
        // Skydive takes the question back, or nobody answers. Neither is a yes.
        test.onAsk={_ in after(0.1){test.withdrawn=true};return true}
        got=try await run("back",pay)
        precondition(got==["failed"])
        test.withdrawn=false
        test.onAsk={_ in after(0.1){test.now+=91};return true}
        got=try await run("silence",pay)
        precondition(got==["failed"] && test.hungUp==0 && test.reviews==0)
        // Hanging up right after a question would cut the owner off.
        let ink:[String:Any]=["type":"computer.ink","tool":"text1","text":"Which table should I book?"]
        got=try await run("question",ink)
        precondition(got==["succeeded"] && test.line.waiting)
        got=try await run("bye1",["type":"computer.hangup"])
        precondition(got==["failed"] && test.hungUp==0)
        // A written answer goes out as the owner's words.
        precondition(!test.say("  \n") && test.say(" The 8:15 one ") && !test.line.waiting)
        precondition(test.channel?.texts==["The 8:15 one"])
        test.present()
        try await test.message(["type":"computer.commands","updates":[["op":"ready","command_id":"bye2","command":["type":"computer.hangup"]] as [String:Any]]])
        precondition(test.hungUp==1)
        // It can still leave when it insists.
        _=try await run("question2",ink)
        for n in 0..<3 {
            test.present()
            try await test.message(["type":"computer.commands","updates":[["op":"ready","command_id":"insist\(n)","command":["type":"computer.hangup"]] as [String:Any]]])
        }
        precondition(test.hungUp==2)
        try await test.message(["type":"session.closed","reason":"hangup"])
        precondition(test.hungUp==3)
        got=try await run("turn",["type":"computer.stop"])
        precondition(got==["succeeded"])
        // What is shown is one clean, short line.
        precondition(OwnerAsk([:]).text=="Take the next step on this screen.")
        precondition(OwnerAsk(["title":"Send\u{7}\n it","message":"SEND it"]).text=="Send it")
        precondition(OwnerAsk(["text":String(repeating:"a",count:900)]).text.count==240)
        func data(_ body:[String:Any])->Data {try! JSONSerialization.data(withJSONObject:body)}
        precondition(CallLine.takesBack(data(["type":"session.closed"])) && CallLine.takesBack(data(["type":"computer.confirm.cancel"])))
        precondition(CallLine.takesBack(data(["type":"computer.commands","updates":[["op":"ready","command":["type":"computer.confirm.cancel"]]]])))
        precondition(!CallLine.takesBack(data(["type":"computer.commands","updates":[["op":"ready","command":["type":"computer.ink","text":"closed"]]]])))
    }
    /// A game can ask for hundreds of taps. Skydive hears about them as they
    /// happen, in messages it accepts.
    static func longRun(_ frame:CGImage) async throws {
        let test=TestSession()
        test.frame=frame
        test.perform={gesture in
            try await Task.sleep(for:.milliseconds(10))
            // The frame sender runs beside the taps, so the view stays current.
            test.pump()
            return try await test.deliver(gesture,id:test.ticket)
        }
        test.present()
        test.channel?.messages.removeAll()
        // Keep exercising real dispatch and batching on the same screen.
        let edits = (0..<40).map { ["op":"ready","command_id":"edit\($0)",
                                   "command":["type":"computer.text","text":"a"]] as [String:Any] }
        try await test.message(["type":"computer.commands","updates":edits])
        precondition(test.events==40)
        var got=await test.drained(40)
        precondition(got==Array(repeating:"succeeded",count:40),"\(test.counters)")
        // Steps keep a quiet call open. Tidying up its drawings doesn't.
        let worked=test.busyAt
        precondition(test.now-worked<1)
        try await test.message(["type":"computer.commands","updates":[["op":"ready","command_id":"clear","command":["type":"computer.annotations.clear"]]]])
        precondition(test.busyAt==worked)
        // A long call forgets old results, never the newest.
        for n in 0..<4100 {test.receipts["old\(n)"]=[:];test.filed.append("old\(n)")}
        try await test.message(ready(["next"]))
        precondition(test.receipts.count==test.filed.count && test.filed.count<4000 && test.receipts["next"] != nil && test.receipts["edit0"]==nil)
        _=await test.drained(42)
        let sizes=test.channel!.messages
        precondition(sizes.map(\.count).max()!<=16 && sizes.count>=5,"\(sizes.map(\.count))")
        // Many short batches that finish at once share messages, a little apart.
        test.sentAt=0
        test.channel?.messages.removeAll()
        for n in 0..<50 {try await test.message(ready(["late\(n)"]),step:0)}
        got=await test.drained(50)
        precondition(got==Array(repeating:"failed",count:50))
        let gaps=zip(test.channel!.times.dropFirst(),test.channel!.times).map{$0-$1}
        precondition(gaps.allSatisfy{$0>=0.024} && test.channel!.messages.allSatisfy{$0.count<=16})
    }
}

struct GlideError:Error { init(_ message:String) {} }
struct Incoming {let bytes:Data;let arrival:Double}
struct RTCDataBuffer {
    let data:Data
    init(data:Data,isBinary:Bool){ self.data=data }
}
final class Sink {
    var messages=[[String]]() {didSet {if messages.isEmpty {times=[]}}}
    var times=[Double](),texts=[String]()
    enum State {case open,closed}
    let readyState=State.open
    func sendData(_ buffer:RTCDataBuffer)->Bool {
        let obj=try! JSONSerialization.jsonObject(with:buffer.data) as! [String:Any]
        if obj["type"] as? String=="input.text.append" {texts.append(obj["text"] as! String);return true}
        times.append(ProcessInfo.processInfo.systemUptime)
        messages.append((obj["results"] as! [[String:Any]]).map{$0["status"] as! String})
        return true
    }
}
final class TestDriver {
    var pose:Int?
    var onIssue: (() -> Void)?
    var last:Gesture?
    enum Outcome {case changed,uncertain,sent}
    var reads=0,attempts=0,result=Outcome.sent,times=[Double]()
    func issueTracked(_ c:Gesture,app:String?,before:Double,display:Int?)async->(Outcome,Int32?) {
        last=c
        onIssue?()
        attempts+=1;times.append(ProcessInfo.processInfo.systemUptime);return (result,nil)
    }
    func resolve(_ name:String)async->String?{nil}
    func current()async->FlightScene?{ reads+=1;return FlightScene(ok:true,pid:42) }
}
final class TestSession {
    enum FlightDevice { static let isPad = false }
    var stranger:Int32?
    var book: TaskBook?
    var counters=[String:Int]()
    var onStep:((SessionStep)->Void)?
    var scrolling=false
    var ended=false,active=true,alive=true,checking=false,pending=false
    var frame:CGImage?
    var lastFrameAt=1e9,lastContext=0.0,arriving=0.0,tapped=0.0,changed=0.0
    var movedAt=0.0,pinchEndedAt=0.0,switchedAt=0.0,sent=[(captured:Double,at:Double)](),settled=0,confirmed=0
    let beat:AsyncStream<Void>.Continuation?=nil
    func settle()async throws {settled+=1}
    func confirm(){confirmed+=1}
    var latestFrame:CGImage? {frame}
    var service:TestSession? {self}
    var replacement:TestSession?
    var session:TestSession? {replacement ?? self}
    var pose:Int?
    var pace=ActionPace(.fast), actionDeadline=Double.infinity
    var ask:OwnerAsk?, resumeGate=ResumeGate()
    var snapshot:(image:CGImage,at:Double)? {frame.map {($0,min(now,lastFrameAt))}}
    var clock:Double?
    var onPause:(() -> Void)?
    var view:UInt64 {revision}
    var clear:(() -> Bool)?
    var wallTime=false
    func pauseInput(_ seconds:Double) async throws {
        try Task.checkCancellation()
        if wallTime {try await wallPause(seconds)} else {now+=seconds}
        onPause?()
    }
    var capture:TestSession? {self}
    var driver:TestDriver?=TestDriver()
    var channel:Sink?=Sink()
    let ticket=UUID()
    var pid:Int32=42, revision:UInt64=1
    var scene=FreshView(),cursor=PilotCursor(width:720,height:1280)
    var receipts=[String:[String:Any]](),filed=[String](),busyAt=0.0
    var origin=0.0,fenceAt=0.0,sentAt=0.0
    private var skew = -ProcessInfo.processInfo.systemUptime
    var now:Double {
        get {clock ?? (10+skew+ProcessInfo.processInfo.systemUptime)}
        set {if clock != nil { clock=newValue } else { skew+=newValue-now }}
    }
    var perform:((Gesture)async throws->Bool)?
    var onError:((FlightFault?)->Void)?
    var onTrouble:((String)->Void)?
    var onHangup:(()->Void)?,onAsk:((OwnerAsk) async->Bool)?,onAsked:((OwnerAsk)->Void)?
    var lastApp=ReturnPlace()
    var line=CallLine(),asked:(id:UUID,yes:Bool?)?,withdrawn=false,hungUp=0,reviews=0
    struct Peek {func asking(){}}
    let peek=Peek()
    var accepted=false,strikes=0,errors=0,trouble:(what:ServiceTrouble,at:Double)?
    var outbox=[[String:Any]](),heldSince=0.0,postedAt=0.0,later:Task<Void,Never>?
    var fault:FlightFault?,notes=[String]()
    /// Results leave a moment apart, so wait for the ones this step expects.
    func drained(_ count:Int)async->[String] {
        let end=ProcessInfo.processInfo.systemUptime+3
        while channel!.messages.joined().count<count,ProcessInfo.processInfo.systemUptime<end {
            try? await Task.sleep(for:.milliseconds(2))
        }
        return Array(channel!.messages.joined())
    }
    var onAnswer:((String)->Void)?
    var rejected=0,taps=0,events=0,switches=0,latencies=[Int]()
    var crashed = false
    func check(_ id:UUID)throws {if crashed {throw CancellationError()};precondition(id==ticket)}
    /// The controls are being repaired. The screen still arrives.
    var repairing=false
    func mediaReady(_ id:UUID)->Bool {id==ticket && !ended}
    func ready(_ id:UUID)->Bool {mediaReady(id) && !repairing}
    /// What the frame sender does with the latest capture.
    func pump(){
        scene.presented(revision,captured:min(lastFrameAt,now),now:now)
        sentAt=now
    }
    func present(){
        now+=0.1
        scene.update(revision,after:now-0.01)
        scene.presented(revision,captured:now,now:now)
        sentAt=now
    }
    func message(_ obj:[String:Any],step:Double=0.01)async throws {
        now+=step
        try await handle(Incoming(bytes:JSONSerialization.data(withJSONObject:obj),arrival:now))
    }
    // The test script inserts the production functions here.
}
