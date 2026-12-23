#!/bin/bash
# Exercise the actual queue with synthetic samples and an in-process sink.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/dive-audio.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
{
cat <<'OBJC'
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
// Advance the capture clock under the queue lock, independent of host load.
static double captureTime = 1;
typedef OSStatus (^RTCAudioDeviceDeliverRecordedDataBlock)(AudioUnitRenderActionFlags*,AudioTimeStamp*,int,int,AudioBufferList*,void*,id);
OBJC
sed 's/NSProcessInfo.processInfo.systemUptime/captureTime/g; /SoloAudio.h/d; /^@implementation SoloAudio /,$d' iOS/App/SoloAudio.m
cat <<'OBJC'
int main(void) {
    @autoreleasepool {
        SoloInputQueue *q=[SoloInputQueue new];
        q->enabled=q->recording=YES;
        q->deliver=^OSStatus(AudioUnitRenderActionFlags *flags,AudioTimeStamp *time,int bus,int n,AudioBufferList *data,void *unused,id x){
            assert(n==Packet);
            return noErr;
        };
        [q->lock lock];
        [q pushLocked:[NSMutableData dataWithLength:Rate*2/3]];
        assert(q->received==16000 && q->dropped==0);
        [q pushLocked:[NSMutableData dataWithLength:Rate*2/3]];
        assert(q->dropped==32000-Capacity);
        [q discardLocked];
        assert(q->dropped==32000);
        [q pushLocked:[NSMutableData dataWithLength:Rate*2/3]];
        NSThread *thread=[[NSThread alloc] initWithBlock:^{[q run];}];
        [thread start];
        // Three 16,000-sample bursts should form exactly 100 packets.
        for (NSUInteger burst=1; burst<=3; burst++) {
            if (burst>1) {
                captureTime+=1.0/3;
                [q pushLocked:[NSMutableData dataWithLength:Rate*2/3]];
            }
            NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:3];
            NSUInteger expected=(burst*16000/Packet)*Packet;
            while(q->delivered<expected && [q->lock waitUntilDate:limit]) {}
            assert(q->delivered==expected && q->dropped==32000);
        }
        // Stale partial packets and complete backlogs still expire.
        [q pushLocked:[NSMutableData dataWithLength:160*2]];
        captureTime+=0.6;
        [q pushLocked:[NSMutableData dataWithLength:Packet*2]];
        assert(q->dropped==32160);
        captureTime+=0.3;
        [q pushLocked:[NSMutableData dataWithLength:Packet*2]];
        assert(q->dropped==32160+Packet);
        q->stopped=YES;
        [q discardLocked];
        [q pushLocked:[NSMutableData dataWithLength:Packet*2]];
        assert(q->received==80000+160+2*Packet);
        assert(q->dropped==32160+2*Packet);
        [q->lock unlock];
        puts("Passed 333 ms microphone burst, bounded overflow, drain and stop");
    }
}
OBJC
} > "$work/check.m"
xcrun clang -fobjc-arc -fblocks -framework Foundation -framework AudioToolbox "$work/check.m" -o "$work/check"
"$work/check"
