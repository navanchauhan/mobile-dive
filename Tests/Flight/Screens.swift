import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

/// Two screens, folds and turns. Pictures are drawn here. No phone is used.
@main struct Screens {
    static let outer=ScreenPose(id:1,width:1398,height:2034,turn:0,screens:2)
    static func inner(_ turn:Int)->ScreenPose {ScreenPose(id:2,width:1878,height:2670,turn:turn,screens:2)}
    static func near(_ a:CGPoint,_ b:CGPoint,_ within:CGFloat=0.004)->Bool {abs(a.x-b.x)<within && abs(a.y-b.y)<within}
    static var count=0
    static func check(_ ok:Bool,_ what:String) {
        guard ok else {fatalError("Failed: \(what)")}
        count+=1
    }

    static func main() async throws {
        let info = [NSLocalizedDescriptionKey: "private sample"]
        func diagnostic(_ domain: String, _ code: Int) -> String? {
            Media.streamDiagnostic(NSError(domain: domain, code: code, userInfo: info), domain: "screen", userStopped: -1)
        }
        check(diagnostic("screen", -1) == nil, "owner stop is not a failure")
        check(diagnostic("screen", -2) == "SCStream -2", "screen error keeps only its code")
        check(diagnostic("private domain", -1) == "other stream error -1", "same code from another domain")
        try VoiceCapture.check()
        let steps:[CaptureStep] = [.category,.activate,.microphone,.screen,.stream]
        check(Set(steps.map{$0.message(-3802)}).count == steps.count,"each start failure has a distinct message")
        check(steps.allSatisfy{$0.message(-3802).contains("(-3802)")},"keep the signed system code")
        check(!CaptureStep.stream.message(-3802).contains("microphone"),"screen failures don't blame the mic")
        poses()
        plans()
        pictures()
        cursor()
        try await calls()
        await tablets()
        print("Passed \(count) screen, fold and touch checks.")
    }

    static func tablets() async {
        let air = CGSize(width: 1640, height: 2360)
        let portrait = CGSize(width: 1068, height: 1536)
        check(ScreenFit.renderSize(air) == portrait, "Air 11-inch M4")
        check(ScreenFit.renderSize(CGSize(width: 1180, height: 820), scale: 2) ==
              CGSize(width: 1536, height: 1068), "Magic Keyboard landscape")
        check(ScreenFit.renderSize(CGSize(width: 2048, height: 1536)) ==
              CGSize(width: 1536, height: 1152), "4:3 landscape")
        check(ScreenFit.renderSize(CGSize(width: 768, height: 1024)) ==
              CGSize(width: 768, height: 1024), "no upscaling")
        check(ScreenFit.renderSize(.zero) == .zero, "missing capture")
        check(ScreenFit.renderSize(CGSize(width: CGFloat.infinity, height: 1)) == .zero, "invalid capture")
        let fresh = PilotInstructions(width: 1068, height: 1536, pad: true).text
        let control = PilotInstructions(width: 1536, height: 1068, pad: true, fromControl: true).text
        check(!control.contains("Start at Home") && control.contains("Stay on the current screen"), "Control Center keeps current app")
        let resumed = PilotInstructions(width: 1536, height: 1068, pad: true, earlier: "{}").text
        check(fresh.contains("Stay in the app that is open") && !fresh.contains("Start at Home") && !resumed.contains("Start at Home"), "stay in open app")
        check(resumed.contains("Stay on the current screen") && !resumed.contains("Afterwards open that app"), "continuation")
        // Duo wide-iPhone gets Split View instructions; non-foldable iPhones and iPads never do.
        let duoPrompt = PilotInstructions(width: 1536, height: 1080, pad: false, folds: true).text
        check(duoPrompt.contains("Open in Split View"), "Duo Split View instructions")
        check(!PilotInstructions(width: 706, height: 1536, pad: false, folds: false).text.contains("Split View"), "plain iPhone has no Split View")
        check(!PilotInstructions(width: 1536, height: 1068, pad: true, folds: true).text.contains("Split View"), "iPad never gets Duo Split View")
        check(!fresh.contains("Split View") && !control.contains("Split View"), "iPad full-screen only")
        // A layout changes text entry, never the continuation or gesture instructions.
        for id in ["tr-t-k0-osx-qwerty-var", TypingLayout.screen.id] {
            UserDefaults.standard.register(defaults: [TypingLayout.preference: id])
            let prompt = PilotInstructions(width: 1536, height: 1068, pad: true, earlier: "{}").text
            check(prompt.contains(TypingLayout.selected(id).instructions), "keyboard on rejoin")
            check(prompt.contains("Stay on the current screen") && !prompt.contains("Start at Home"), "layout with continuation")
            check(prompt.contains(PilotCursor.pinchPrefix) && prompt.contains(PilotCursor.holdPrefix), "layout with iPad gestures")
        }
        UserDefaults.standard.register(defaults: [TypingLayout.preference: TypingLayout.defaultID])
        check(PilotInstructions(width: 706, height: 1536).text.contains("portrait iPhone"), "iPhone prompt")
        check(!PilotInstructions(width: 706, height: 1536).text.contains(PilotCursor.pinchPrefix), "iPhone unchanged")
        check(PinchDirection.zoomIn.scale == 2 && PinchDirection.zoomOut.scale == 0.5, "bounded pinch scales")
        let center = CGPoint(x: 0.37, y: 0.58)
        let media = Media()
        let aim = CGPoint(x: 0.27, y: 0.82)
        for turn in 0...3 {
            let pose = ScreenPose(id: 1, width: 1640, height: 2360, turn: turn, screens: 1)
            let panelPoint = pose.touch(aim)
            let raw = spot(panelPoint, air)
            let upright = media.screen(raw, .init(marked: turn), pose: pose)
            let size = upright.extent.size
            check(size == pose.size(within: 1536), "turned Air frame")
            let prompt = PilotInstructions(width: Int(size.width), height: Int(size.height), pad: true).text
            check(prompt.contains("[[skydive:zoom:in:X:Y]]") && prompt.contains("[[skydive:zoom:out:X:Y]]"), "iPad pinch instructions")
            let edge = turn % 2 == 0 ? CGPoint(x: 0.1,y: 0.5) : CGPoint(x: 0.5,y: 0.1)
            check(pose.pinchCenter(edge) == nil, "both fingers must stay on the panel")
            check(prompt.contains(turn % 2 == 0 ? "portrait iPad" : "landscape iPad") &&
                  prompt.contains("\(Int(size.width)) by \(Int(size.height)) pixels"), "prompt describes sent frame")
            let image = media.renderer.createCGImage(upright, from: upright.extent)!
            check(near(brightest(image), aim), "visible spot for turn \(turn)")
            if turn % 2 == 1 {
                let oriented = media.screen(spot(aim, size), .init(), pose: pose)
                check(near(brightest(media.renderer.createCGImage(oriented, from: oriented.extent)!), aim),
                      "already landscape")
            }
            for canvas in [size, portrait] {
                let w = Int(canvas.width), h = Int(canvas.height)
                let output = await SkydiveRenderer(width: w, height: h).prepare(image, time: Date(), compareWith: nil)!
                let sent = CIImage(cvPixelBuffer: output.buffer)
                let seen = brightest(media.renderer.createCGImage(sent, from: sent.extent)!)
                let area = ScreenFit.area(of: size, in: canvas)
                var cursor = PilotCursor(width: w, height: h, area: area)
                guard case .action(.tap(let point))? = try? cursor.decode(
                    ["type": "computer.click", "x": seen.x * canvas.width, "y": seen.y * canvas.height], now: 0) else {
                    return check(false, "Air tap rejected")
                }
                check(near(pose.touch(point), panelPoint), "Air image to panel after turn \(turn)")
                var zoom = PilotCursor(width: w, height: h, allowsPinch: true).showing(area).idle
                let x = Int((area.minX + center.x * area.width) * canvas.width)
                let y = Int((area.minY + center.y * area.height) * canvas.height)
                let hold = "[[skydive:hold:\(x):\(y)]]"
                guard case .action(let held)? = try? zoom.decode(["type":"computer.text","text":hold],now:0),
                      case .hold(let a,let b)? = held.phoneGesture else {return check(false,"missing hold")}
                check(near(pose.touch(CGPoint(x:a,y:b)),pose.touch(center)), "long press maps through panel turn")
                for direction in [PinchDirection.zoomIn, .zoomOut] {
                    let text = "[[skydive:zoom:\(direction.rawValue):\(x):\(y)]]"
                    guard case .action(let action)? = try? zoom.decode(["type":"computer.text","text":text],now:0),
                          case .pinch(let u,let v,let way)? = action.phoneGesture,
                          let target = pose.pinchCenter(CGPoint(x:u,y:v)) else { return check(false,"missing pinch") }
                    check(direction == way && near(target,pose.touch(center)), "pinch mapped through bars and panel turn")
                }
                if area.height < 1 {
                    check((try? zoom.decode(["type":"computer.text","text":"[[skydive:zoom:in:100:0]]"],now:1)) == nil,
                          "rotation bars reject pinch")
                    check((try? cursor.decode(["type":"computer.click","x":100,"y":0],now:1)) == nil,
                          "rotation bars reject input")
                }
            }
        }
    }

    static func poses() {
        let said=#"{"ok":true,"id":2,"width":1878,"height":2670,"turn":1,"screens":2}"#
        check((try? JSONDecoder().decode(ScreenPose.self,from:Data(said.utf8)))==inner(1),"the device's answer is read")
        check((try? JSONDecoder().decode(ScreenPose.self,from:Data(#"{"ok":false,"reason":"timeout"}"#.utf8)))==nil,"a failure is no screen")
        check(inner(1).upright==CGSize(width:2670,height:1878) && outer.upright==CGSize(width:1398,height:2034),"upright sizes")
        check(inner(1).size(within:1536)==CGSize(width:1536,height:1080),"an open phone is wide")
        check(outer.size(within:1536)==CGSize(width:1056,height:1536),"a closed one is tall")
        check(ScreenPose(id:1,width:1206,height:2622,turn:0,screens:1).folds==false,"other phones don't fold")
        // Measured on an open iPhone Duo: where raw panel points landed.
        for (panel,seen) in [((0.25,0.25),(713.0,167.0)),((0.75,0.25),(713,501)),((0.25,0.75),(237,167))] {
            let at=inner(1).touch(CGPoint(x:seen.0/951,y:seen.1/669))
            check(near(at,CGPoint(x:panel.0,y:panel.1)),"a tap lands where it was measured")
        }
    }

    static func plans() {
        func plan(_ w:CGFloat,_ h:CGFloat,_ pose:ScreenPose,marked:Int=0,content:[CGRect]=[],dark:Bool=false)->ScreenFit.Plan {
            ScreenFit.plan(CGSize(width:w,height:h),marked:marked,content:content,pose:pose){_ in dark}
        }
        func whole(_ w:CGFloat,_ h:CGFloat)->CGRect {CGRect(x:0,y:0,width:w,height:h)}
        check(plan(1398,2034,outer) == .init(crop:whole(1398,2034),turn:0),"closed, the frame is the screen")
        for turn in 0..<4 {check(plan(2007,2853,inner(turn)) == .init(crop:whole(2007,2853),turn:turn),"open, iOS leaves the panel's frame unturned")}
        check(plan(2853,2007,inner(1)).turn==0,"a frame iOS turned already stays")
        check(plan(2007,2853,inner(3),marked:3).turn==3,"iOS says how it is turned")
        // The part in use, in points with a scale, beside its misreading.
        let part=CGRect(x:0,y:0,width:466,height:678)
        let scaled=part.applying(CGAffineTransform(scaleX:3,y:3))
        check(plan(2853,2034,outer,content:[scaled,part]).crop==scaled,"the attached part is used in pixels")
        check(plan(1398,2034,outer,content:[scaled.applying(.init(scaleX:3,y:3)),scaled]).crop==scaled,"one already in pixels too")
        check(plan(1398,2034,outer,content:[CGRect(x:0,y:0,width:90,height:131)]).crop==whole(1398,2034),"a tiny part is a misreading")
        // Closed after it was open: the outer screen with bars at the sides.
        let bars=plan(2853,2007,outer,dark:true)
        check(bars.turn==0 && ScreenFit.alike(bars.crop.size,outer.panel) && bars.crop.midX==1426.5,"black bars are cut off")
        check(plan(2853,2007,outer,dark:false) == .init(crop:whole(2853,2007),turn:0),"without bars it was stretched")
        check(plan(1398,2034,inner(1),dark:true).crop.width==1398,"open after it was closed")
        check(ScreenFit.note(CGSize(width:2853,height:2034),marked:0,content:[scaled,part],plan:.init(crop:scaled,turn:0)) ==
            "2853x2034 marked 0 part 466x678 at 0,0 · used 1398x2034 at 0,0 turned 0","a report says what iOS shared")
        check(!ScreenFit.alike(outer.panel,inner(0).panel),"the two screens are told apart")
    }

    /// Paint a spot on the panel where a tap would land. The upright picture
    /// must show it where the tap was aimed, however iOS delivers the frame.
    static func pictures() {
        let media=Media()
        let aims=[CGPoint(x:0.2,y:0.3),CGPoint(x:0.8,y:0.15),CGPoint(x:0.35,y:0.9)]
        for pose in [outer,inner(0),inner(1),inner(2),inner(3)] {
            for aim in aims {
                let panel=spot(pose.touch(aim),CGSize(width:pose.width/3,height:pose.height/3))
                func find(_ image:CIImage,_ shape:Media.Shape,_ what:String) {
                    let out=media.screen(image,shape,pose:pose)
                    let size=pose.size(within:1536)
                    check(out.extent==CGRect(origin:.zero,size:size),"\(what) has the screen's size")
                    let seen=brightest(media.renderer.createCGImage(out,from:out.extent,format:.RGBA8,colorSpace:media.space)!)
                    check(near(seen,aim,0.012),"\(what) turned \(pose.turn): \(seen) for \(aim)")
                }
                find(panel,.init(),"the panel's frame")
                let edge=CGRect(x:0,y:0,width:1400,height:1400)
                let fit=ScreenFit.fitted(panel.extent.size,in:edge)
                let barred=panel.transformed(by:CGAffineTransform(scaleX:fit.width/panel.extent.width,y:fit.height/panel.extent.height)
                    .concatenating(CGAffineTransform(translationX:fit.minX,y:fit.minY)))
                    .composited(over:CIImage(color:.black).cropped(to:edge))
                find(barred,.init(),"a frame with bars")
                if pose.turn != 0 {find(panel,.init(marked:pose.turn),"a marked frame")}
            }
        }
    }
    static func spot(_ at:CGPoint,_ size:CGSize)->CIImage {
        let context=CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red:0.3,green:0.3,blue:0.3,alpha:1))
        context.fill(CGRect(origin:.zero,size:size))
        context.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1))
        context.fill(CGRect(x:at.x*size.width-7,y:(1-at.y)*size.height-7,width:14,height:14))
        return CIImage(cgImage:context.makeImage()!)
    }
    /// The middle of the white pixels, as fractions from the top left.
    static func brightest(_ image:CGImage)->CGPoint {
        let w=image.width,h=image.height
        var bytes=[UInt8](repeating:0,count:w*h)
        bytes.withUnsafeMutableBytes {
            let context=CGContext(data:$0.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        }
        var x=0.0,y=0.0,n=0.0
        for row in 0..<h {for column in 0..<w where bytes[row*w+column]>200 {x+=Double(column)+0.5;y+=Double(row)+0.5;n+=1}}
        return n==0 ? CGPoint(x:-1,y:-1) : CGPoint(x:x/n/Double(w),y:y/n/Double(h))
    }

    static func cursor() {
        func tap(_ cursor:inout PilotCursor,_ body:[String:Any])->CGPoint? {
            guard case .action(.tap(let p))?=try? cursor.decode(body.merging(["type":"computer.click"]){a,_ in a},now:0) else {return nil}
            return p
        }
        var plain=PilotCursor(width:1056,height:1536)
        check(near(tap(&plain,["x":528,"y":384])!,CGPoint(x:0.5,y:0.25)),"whole picture")
        // The call began closed and the phone was opened.
        let area=ScreenFit.area(of:inner(1).size(within:1536),in:CGSize(width:1056,height:1536))
        check(area.width==1 && abs(area.midY-0.5)<0.001 && area.height<0.5,"the open screen gets bars above and below")
        var open=plain.showing(area)
        check(tap(&open,["x":528,"y":100])==nil && tap(&open,["x":528,"y":1500])==nil,"a tap on a bar is refused")
        check(near(tap(&open,["x":528,"y":768])!,CGPoint(x:0.5,y:0.5)),"the middle stays the middle")
        let top=Double(area.minY*1536)
        check(near(tap(&open,["x":264,"y":top+1])!,CGPoint(x:0.25,y:0),0.01),"the bar's edge is the screen's")
        _=try? open.decode(["type":"computer.move","x":528,"y":768],now:0)
        let moved=tap(&open,["x":["relative":105.6],"y":["relative":0]])!
        check(near(moved,CGPoint(x:0.6,y:0.5)),"relative moves are in picture pixels")
        check(open.idle.area==area && open.idle.point==nil,"a fresh cursor keeps the screen's place")
        open=open.idle
        if case .action(.drag(let a,let b,_))?=try? open.decode(["type":"computer.scroll","dy":-20],now:0) {
            check(near(a,CGPoint(x:0.5,y:0.85)) && near(b,CGPoint(x:0.5,y:0.15)),"scrolls use the whole screen")
        } else {check(false,"scroll")}
    }

    /// What the model sees and where its tap goes agree after a fold too.
    static func calls() async throws {
        let canvas=(w:1056,h:1536)
        for pose in [outer,inner(1),inner(0)] {
            let size=pose.size(within:1536),aim=CGPoint(x:0.7,y:0.2)
            let picture=CIContext().createCGImage(spot(aim,size),from:CGRect(origin:.zero,size:size))!
            let sent=await SkydiveRenderer(width:canvas.w,height:canvas.h).prepare(picture,time:Date(),compareWith:nil)!
            let image=CIContext().createCGImage(CIImage(cvPixelBuffer:sent.buffer),from:CGRect(x:0,y:0,width:canvas.w,height:canvas.h))!
            let seen=brightest(image)
            var cursor=PilotCursor(width:canvas.w,height:canvas.h).showing(ScreenFit.area(of:size,in:CGSize(width:canvas.w,height:canvas.h)))
            guard case .action(.tap(let p))?=try? cursor.decode(["type":"computer.click","x":Double(seen.x)*1056,"y":Double(seen.y)*1536],now:0) else {
                return check(false,"tap in a call")
            }
            check(near(p,aim,0.012),"seen and tapped in the same place: \(p)")
        }
        for size in [CGSize(width:1536,height:1080),CGSize(width:1056,height:1536)] {
            let half=CIImage(color:.white).cropped(to:CGRect(x:0,y:0,width:size.width/2,height:size.height))
                .composited(over:CIImage(color:.black).cropped(to:CGRect(origin:.zero,size:size)))
            check(ScreenFrame.hasContrast(CIContext().createCGImage(half,from:half.extent)!),"a wide screen is a screen")
        }
    }
}

final class Media {
    let renderer=CIContext(options:[.useSoftwareRenderer:true,.cacheIntermediates:false])
    let space=CGColorSpace(name:CGColorSpace.sRGB)!
    var said=""
    func described(_ text:String){said=text}
    // The test script inserts the production functions here.
}
