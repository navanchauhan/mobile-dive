#!/bin/bash
# Compile the release input switch against local recording implementations.
set -euo pipefail
cd "$(dirname "$0")/../.."
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
cp iOS/App/KeyboardLayouts.json "$w/"
cat >"$w/Pinch.swift" <<'SWIFT'
import Foundation
private var swipes = [(Double,Double,Double,Double,UInt32)](), taps = [CGPoint]()
private var calls = [(Double,Double,Double,Double,UInt32)](), releases=0, accepted=true
func rr_device_pinch(_ device:Int, _ x:Double,_ y:Double,_ scale:Double,_ angle:Double,_ duration:UInt32)->UnsafeMutablePointer<CChar>? {
    calls.append((x,y,scale,angle,duration))
    return strdup(accepted ? #"{"ok":true}"# : #"{"ok":false}"#)
}
func rr_string_free(_ p:UnsafeMutablePointer<CChar>){ releases+=1;free(p) }
func rr_device_tap(_ d:Int,_ x:Double,_ y:Double)->UnsafeMutablePointer<CChar>? {
    taps.append(CGPoint(x:x,y:y))
    return strdup(#"{"ok":true}"#)
}
func rr_device_swipe(_ d:Int,_ x:Double,_ y:Double,_ a:Double,_ b:Double,_ t:UInt32)->UnsafeMutablePointer<CChar>? {
    swipes.append((x,y,a,b,t))
    return strdup(#"{"ok":true}"#)
}
func rr_device_activate(_ d:Int,_ s:String)->UnsafeMutablePointer<CChar>? {
    precondition(s=="fixture")
    return strdup(accepted ? #"{"ok":true,"pid":42}"# : #"{"ok":false,"pid":42}"#)
}
private var typed = [[UInt16]]()
func rr_device_type_layout(_ d:Int,_ codes:UnsafePointer<UInt16>?,_ count:Int)->UnsafeMutablePointer<CChar>? {
    typed.append(Array(UnsafeBufferPointer(start: codes, count: count)))
    return strdup(#"{"ok":true}"#)
}
func rr_device_type(_ d:Int,_ s:String)->UnsafeMutablePointer<CChar>? {fatalError("unexpected typing")}
func rr_device_button(_ d:Int,_ s:String)->UnsafeMutablePointer<CChar>? {fatalError()}
final class Driver {
    struct Link {let device:Int?=1}
    let link=Link()
    var stopped=false
    var pose:ScreenPose?
    func serial<T>(_ f:()->T) async ->T {f()}
SWIFT
sed -n '/^    enum Delivery /p; /^    func issueTracked(_ input:/,/^    }$/p; /^    func issue(_ input:/,/^    }$/p' iOS/App/FlightDriver.swift >>"$w/Pinch.swift"
cat >>"$w/Pinch.swift" <<'SWIFT'
}
@main struct Test {
    static func main() async {
        let d=Driver()
        func pose(_ t:Int)->ScreenPose {ScreenPose(id:1,width:1640,height:2360,turn:t,screens:1)}
        func send(_ expected:Driver.Delivery,_ p:ScreenPose?,_ action:Gesture = .pinch(0.4,0.6,.zoomIn),deadline:Double = .infinity)async {
            let result=await d.issue(action,before:deadline,display:p)
            precondition(result==expected)
        }
        await send(.changed,nil)
        for t in 0...3 {
            d.pose=pose(t)
            await send(.changed,pose((t+1)%4))
            await send(.changed,d.pose,.pinch(0.01,0.01,.zoomIn))
            await send(.changed,d.pose,.pinch(.nan,0.5,.zoomIn))
            await send(.changed,d.pose,deadline:0)
            d.stopped=true;await send(.changed,d.pose);d.stopped=false
            let start=pose(t).touch(CGPoint(x:0.4,y:0.6))
            let end=pose(t).touch(CGPoint(x:0.7,y:0.3))
            await send(.sent,d.pose,.tap(0.4,0.6))
            precondition(taps.last==start)
            await send(.changed,nil,.hold(0.4,0.6))
            await send(.changed,pose((t+1)%4),.hold(0.4,0.6))
            await send(.changed,d.pose,.hold(0,0))
            await send(.sent,d.pose,.hold(0.4,0.6))
            let held=swipes.last!
            precondition(held.0==start.x && held.1==start.y && held.2==start.x && held.3==start.y && held.4==704)
            await send(.sent,d.pose,.hold(0.4,0.6,Gesture.press))
            precondition(swipes.last!.4==900)
            await send(.changed,d.pose,.hold(0.4,0.6,6))
            await send(.sent,d.pose,.drag(0.4,0.99,0.7,0.99,0.2))
            let safe=swipes.last!,a=pose(t).touch(CGPoint(x:0.4,y:0.955)),b=pose(t).touch(CGPoint(x:0.7,y:0.955))
            precondition(safe.0==a.x && safe.1==a.y && safe.2==b.x && safe.3==b.y)
            await send(.sent,d.pose,.drag(0.4,0.6,0.7,0.3,0.4))
            let drag=swipes.last!
            precondition(drag.0==start.x && drag.1==start.y && drag.2==end.x && drag.3==end.y && drag.4==400)
            for direction in [PinchDirection.zoomIn,.zoomOut] {
                let n=calls.count
                await send(.sent,d.pose,.pinch(0.4,0.6,direction))
                let c=calls.last!,p=pose(t).touch(CGPoint(x:0.4,y:0.6))
                precondition(calls.count==n+1 && c.0==p.x && c.1==p.y && c.2==direction.scale && c.3==0 && c.4==400)
            }
        }
        accepted=false
        await send(.uncertain,d.pose)
        precondition(calls.count==9 && taps.count==4 && swipes.count==16 && releases==29)
        for success in [true,false] {
            accepted=success
            let (receipt,pid)=await d.issueTracked(.open("App"),app:"fixture",before:.infinity,display:nil)
            precondition((receipt == .sent) == success && pid == (success ? 42:nil))
        }
        precondition(releases==31)
        UserDefaults.standard.register(defaults: [TypingLayout.preference: "tr-t-k0-osx-qwerty-var"])
        await send(.sent,d.pose,.text("iİıI"))
        await send(.changed,pose(0),.text("iİıI"))
        await send(.changed,d.pose,.text("iİıI🧭"))
        await send(.changed,d.pose,.text("[[skydive:zoom:in:100:200]]"))
        precondition(typed == [[0x34,0x134,0x0C,0x10C]] && releases == 32)
        print("PASS Turkish Q at the native boundary, rotated layout, partial text and reserved commands refused")
        print("PASS activation PID accepted only on success")
        print("PASS FlightDriver.issue with simulated native boundary. Both directions in 4 rotations, cancelled, expired, changed or missing pose, invalid center and uncertain delivery. 29 calls and 29 releases including tap, long press and drag. No typing or retry.")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library iOS/App/{LaunchName,Channel,TypingLayout,FlightPolicy,ScreenPose,TapReceipt}.swift "$w/Pinch.swift" -o "$w/check"
"$w/check"
