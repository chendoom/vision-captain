// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VideoToolbox
import CoreVideo
import CoreMedia

final class Ctx { var starts=[Int64:UInt64](); var lat=[Double](); var bytes=0; var firstPTS=true; let lock=NSLock(); var out=0 }
func now()->UInt64{ DispatchTime.now().uptimeNanoseconds }
func mkPool(_ w:Int,_ h:Int)->CVPixelBufferPool{
  var p:CVPixelBufferPool?
  let a:[String:Any]=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,kCVPixelBufferWidthKey as String:w,kCVPixelBufferHeightKey as String:h,kCVPixelBufferIOSurfacePropertiesKey as String:[:]]
  CVPixelBufferPoolCreate(nil,nil,a as CFDictionary,&p); return p!
}
var noiseBand=false
func fill(_ b:CVPixelBuffer,_ n:Int){
  CVPixelBufferLockBaseAddress(b,[])
  let w=CVPixelBufferGetWidth(b),h=CVPixelBufferGetHeight(b)
  let y=CVPixelBufferGetBaseAddressOfPlane(b,0)!.assumingMemoryBound(to:UInt8.self); let ys=CVPixelBufferGetBytesPerRowOfPlane(b,0)
  let c=CVPixelBufferGetBaseAddressOfPlane(b,1)!.assumingMemoryBound(to:UInt8.self); let cs=CVPixelBufferGetBytesPerRowOfPlane(b,1)
  // game-like: moving gradient + fast-panning blocks + a noise band
  let step=4
  var r:UInt32=UInt32(truncatingIfNeeded:n &* 2654435761)
  for row in stride(from:0,to:h,by:step){
    for col in stride(from:0,to:w,by:step){
      let bx=((col+n*14)/64)&1, by=((row+n*6)/64)&1
      var v=UInt8(truncatingIfNeeded:(col/8+row/8+n*3)) &+ UInt8((bx^by)*70)
      if noiseBand && row>h/2 && row<h*3/4 { r=r &* 1664525 &+ 1013904223; v=UInt8(truncatingIfNeeded:r>>24) }
      for yy in 0..<step { let p=y+(row+yy)*ys+col; for xx in 0..<step where col+xx<w && row+yy<h {p[xx]=v} }
    }
  }
  for row in 0..<(h/2){ memset(c+row*cs,Int32(128+(row+n)%40),w) }
  CVPixelBufferUnlockBaseAddress(b,[])
}
func pct(_ a:[Double],_ p:Double)->Double{ let s=a.sorted(); return s[min(s.count-1,Int(Double(s.count)*p))] }
func run(codec:CMVideoCodecType,name:String,w:Int,h:Int,fps:Int,mbps:Int,lowLat:Bool){
  let spec:[String:Any] = lowLat ? [kVTVideoEncoderSpecification_EnableLowLatencyRateControl as String:true,kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String:true] : [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String:true]
  let ctx=Ctx(); var s:VTCompressionSession?
  let cb:VTCompressionOutputCallback={ refcon,src,st,fl,sb in
    guard let sb=sb else {return}
    let c=Unmanaged<Ctx>.fromOpaque(refcon!).takeUnretainedValue()
    let t=now(); let pts=CMSampleBufferGetPresentationTimeStamp(sb).value
    c.lock.lock(); if let st=c.starts[pts]{ c.lat.append(Double(t-st)/1e6) }; c.bytes+=CMSampleBufferGetTotalSampleSize(sb); c.out+=1; c.lock.unlock()
  }
  let rc=VTCompressionSessionCreate(allocator:nil,width:Int32(w),height:Int32(h),codecType:codec,encoderSpecification:spec as CFDictionary,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:cb,refcon:Unmanaged.passUnretained(ctx).toOpaque(),compressionSessionOut:&s)
  guard rc==noErr,let ses=s else { print(String(format:"%-6@ %dx%d lowLat=%@ : create failed %d",name as NSString,w,h,lowLat ? "y":"n",rc)); return }
  VTSessionSetProperty(ses,key:kVTCompressionPropertyKey_RealTime,value:kCFBooleanTrue)
  VTSessionSetProperty(ses,key:kVTCompressionPropertyKey_AllowFrameReordering,value:kCFBooleanFalse)
  VTSessionSetProperty(ses,key:kVTCompressionPropertyKey_AverageBitRate,value:(mbps*1_000_000) as CFNumber)
  VTSessionSetProperty(ses,key:kVTCompressionPropertyKey_ExpectedFrameRate,value:fps as CFNumber)
  VTSessionSetProperty(ses,key:kVTCompressionPropertyKey_MaxKeyFrameInterval,value:(fps*2) as CFNumber)
  VTCompressionSessionPrepareToEncodeFrames(ses)
  let pool=mkPool(w,h)
  // pre-render 30 frames so the fill cost is excluded
  var frames=[CVPixelBuffer]()
  for i in 0..<30 { var b:CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil,pool,&b); fill(b!,i); frames.append(b!) }
  let total=fps*8; let period=UInt64(1_000_000_000/fps); let t0=now()
  for i in 0..<total {
    let target=t0+UInt64(i)*period
    while now()<target { usleep(100) }
    let st=now(); ctx.lock.lock(); ctx.starts[Int64(i)]=st; ctx.lock.unlock()
    VTCompressionSessionEncodeFrame(ses,imageBuffer:frames[i%30],presentationTimeStamp:CMTime(value:Int64(i),timescale:Int32(fps)),duration:CMTime(value:1,timescale:Int32(fps)),frameProperties:nil,sourceFrameRefcon:nil,infoFlagsOut:nil)
  }
  VTCompressionSessionCompleteFrames(ses,untilPresentationTimeStamp:.invalid)
  VTCompressionSessionInvalidate(ses)
  ctx.lock.lock(); let l=Array(ctx.lat.dropFirst(fps)); let b=ctx.bytes; ctx.lock.unlock()
  print(String(format:"%-6@ %4dx%-4d %3dfps %3dMbps lowLatRC=%@  median %6.2f ms  p95 %6.2f  p99 %6.2f  max %6.2f  outMbps %5.1f  frames %d/%d",name as NSString,w,h,fps,mbps,lowLat ? "y":"n",pct(l,0.5),pct(l,0.95),pct(l,0.99),l.max() ?? 0,Double(b)*8/8.0/1e6,ctx.out,total))
}
print("HW encoders:")
var list:CFArray?; VTCopyVideoEncoderList(nil,&list)
for e in (list as! [[String:Any]]){ let n=e[kVTVideoEncoderList_DisplayName as String] as? String ?? ""; let hw=e[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool ?? false; if hw { print("  ",n) } }
for (c,n) in [(kCMVideoCodecType_H264,"H.264"),(kCMVideoCodecType_HEVC,"HEVC"),(kCMVideoCodecType_AV1,"AV1")]{ print(" HW decode",n,VTIsHardwareDecodeSupported(c)) }

func burn(){ usleep(1_500_000) }
print("--- A: default real-time first, then low-latency RC; no noise band")
noiseBand=false
for (c,n) in [(kCMVideoCodecType_H264,"H.264"),(kCMVideoCodecType_HEVC,"HEVC")]{
  for (w,h,m) in [(1920,1080,30),(1920,1080,60),(3840,2160,60),(3840,2160,120)]{
    run(codec:c,name:n,w:w,h:h,fps:60,mbps:m,lowLat:false); burn()
    run(codec:c,name:n,w:w,h:h,fps:60,mbps:m,lowLat:true); burn()
  }
}
print("--- B: worst case noise band, HEVC default vs low-latency")
noiseBand=true
for (w,h,m) in [(1920,1080,30),(3840,2160,80)]{
  run(codec:kCMVideoCodecType_HEVC,name:"HEVC",w:w,h:h,fps:60,mbps:m,lowLat:false); burn()
  run(codec:kCMVideoCodecType_HEVC,name:"HEVC",w:w,h:h,fps:60,mbps:m,lowLat:true); burn()
}
