//
//  RESTProbe.h
//  IPCCLock
//
//  v2.2 诊断用：探测 CommCenter 的 XPC 服务（com.apple.commcenter.mobile-helper-rest 等），
//  看沙盒是否允许 mach-lookup，以及发一条消息会拿到什么回复。
//

#import <Foundation/Foundation.h>

/// 探测一个 Mach 服务：创建连接 → 发一条测试字典 → 把结果回调出来。
/// 结果字典键：service / peerPid / kind("error"|"reply") / err("CONNECTION_INVALID"…) / description / stage
void rp_probe(NSString *serviceName, void (^done)(NSDictionary *result));
