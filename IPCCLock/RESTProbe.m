//
//  RESTProbe.m
//  IPCCLock
//
//  v2.2 诊断用 XPC 探针。
//

#import "RESTProbe.h"
#import <xpc/xpc.h>
#import <dlfcn.h>
#import <stdlib.h>

// iOS SDK 把 xpc_connection_create_mach_service / xpc_connection_get_pid 标成不可用，
// 运行时在 libxpc 里就能用，所以用 dlsym 拿符号。
typedef xpc_connection_t (*rp_create_fn)(const char *, dispatch_queue_t, uint64_t);
typedef pid_t (*rp_getpid_fn)(xpc_connection_t);

static rp_create_fn rp_create_mach_service(void) {
    static rp_create_fn f = NULL;
    if (!f) f = (rp_create_fn)dlsym(RTLD_DEFAULT, "xpc_connection_create_mach_service");
    return f;
}

static rp_getpid_fn rp_get_pid(void) {
    static rp_getpid_fn f = NULL;
    if (!f) f = (rp_getpid_fn)dlsym(RTLD_DEFAULT, "xpc_connection_get_pid");
    return f;
}

static NSString *rp_desc(xpc_object_t obj) {
    if (!obj) return @"(null)";
    const char *d = xpc_copy_description(obj);
    NSString *s = d ? [NSString stringWithUTF8String:d] : @"(no description)";
    if (d) free((void *)d);
    return s;
}

void rp_probe(NSString *serviceName, void (^done)(NSDictionary *result)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        out[@"service"] = serviceName ?: @"";

        rp_create_fn create_fn = rp_create_mach_service();
        if (!create_fn) {
            out[@"stage"] = @"找不到 xpc_connection_create_mach_service 符号";
            done(out);
            return;
        }
        xpc_connection_t conn = create_fn(serviceName.UTF8String, NULL, 0);
        if (!conn) {
            out[@"stage"] = @"xpc_connection_create_mach_service 返回 NULL";
            done(out);
            return;
        }

        __block BOOL sawEventError = NO;

        xpc_connection_set_event_handler(conn, ^(xpc_object_t event) {
            // 连接被拒 / 断开时这里会收到 XPC_ERROR_CONNECTION_*，事件回调里的回复也会带同样的 error。
            if (xpc_get_type(event) == XPC_TYPE_ERROR) {
                sawEventError = YES;
            }
        });
        xpc_connection_resume(conn);

        rp_getpid_fn getpid_fn = rp_get_pid();
        out[@"peerPid"] = @(getpid_fn ? (int)getpid_fn(conn) : -2);

        xpc_object_t msg = xpc_dictionary_create(NULL, NULL, 0);
        xpc_dictionary_set_string(msg, "probe", "ipcc-lock");
        xpc_dictionary_set_string(msg, "method", "GET");
        xpc_dictionary_set_string(msg, "path", "/cc/props/sa_capability_status");

        dispatch_queue_t q = dispatch_queue_create("com.fengqing.ipcclock.rp", DISPATCH_QUEUE_SERIAL);
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block BOOL got = NO;

        xpc_connection_send_message_with_reply(conn, msg, q, ^(xpc_object_t reply) {
            if (reply == NULL) {
                out[@"kind"] = @"error";
                out[@"err"] = @"reply==NULL";
            } else if (xpc_get_type(reply) == XPC_TYPE_ERROR) {
                out[@"kind"] = @"error";
                if (reply == XPC_ERROR_CONNECTION_INVALID) out[@"err"] = @"CONNECTION_INVALID";
                else if (reply == XPC_ERROR_CONNECTION_INTERRUPTED) out[@"err"] = @"CONNECTION_INTERRUPTED";
                else out[@"err"] = rp_desc(reply);
                out[@"description"] = rp_desc(reply);
            } else {
                out[@"kind"] = @"reply";
                out[@"description"] = rp_desc(reply);
            }
            got = YES;
            dispatch_semaphore_signal(sem);
        });

        dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC));
        dispatch_semaphore_wait(sem, deadline);
        if (!got) out[@"stage"] = @"4 秒内没有回复（超时）";
        if (sawEventError && !got) out[@"stage"] = @"(事件回调收到了 error)";

        xpc_connection_cancel(conn);
        done(out);
    });
}
