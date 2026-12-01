#import <AppKit/AppKit.h>
#import "hidapi.h"
#import "hidapi_darwin.h"
#import "protocol.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>

static volatile sig_atomic_t running=1;
static void stopSignal(int sig) { (void)sig; running=0; }
static double now(void) { return NSDate.date.timeIntervalSince1970; }
static NSDictionary *failure(NSString *s) { return @{ @"ok":@NO, @"error":s }; }
static NSString *clip(id s, NSUInteger n) {
    if (![s isKindOfClass:NSString.class]) return @"";
    return [s substringToIndex:MIN([s length],n)];
}
static NSData *json(id o) { return [NSJSONSerialization dataWithJSONObject:o options:0 error:NULL]; }
static id parse(NSData *d) { return d?[NSJSONSerialization JSONObjectWithData:d options:0 error:NULL]:nil; }
static void printJSON(id o) { NSData *d=json(o); fwrite(d.bytes,1,d.length,stdout); puts(""); }
static NSString *rootPath(void) {
    return [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByDeletingLastPathComponent];
}
static NSString *dataPath(void) {
    const char *p=getenv("STREAM_DECK_HOME");
    // This is a shared per-user USB broker, not a per-install plugin cache.
    // Classic hooks receive CLAUDE_PLUGIN_DATA; Mods process.run does not.
    // Deliberately ignore it so both clients always reach the same daemon.
    return p&&*p?[@(p) stringByStandardizingPath]:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/claude-stream-deck"];
}
static NSString *socketPath(void) { return [dataPath() stringByAppendingPathComponent:@"bridge.sock"]; }
static BOOL privateDirectory(void) {
    NSString *path=dataPath(); struct stat s;
    if (lstat(path.fileSystemRepresentation,&s)==0) {
        if (!S_ISDIR(s.st_mode) || s.st_uid!=getuid() || (s.st_mode&0077)) return NO;
        return YES;
    }
    if (errno!=ENOENT) return NO;
    return [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:NULL];
}
static int connectSocket(void) {
    struct stat st;
    if (!privateDirectory() || lstat(socketPath().fileSystemRepresentation,&st)!=0 ||
        !S_ISSOCK(st.st_mode) || st.st_uid!=getuid()) return -1;
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    if (strlen(socketPath().fileSystemRepresentation)>=sizeof(addr.sun_path)) return -1;
    strlcpy(addr.sun_path,socketPath().fileSystemRepresentation,sizeof(addr.sun_path));
    int fd=socket(AF_UNIX,SOCK_STREAM,0); if (fd<0) return -1;
    struct timeval tv={.tv_sec=2};
    setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv));
    setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tv,sizeof(tv));
    if (connect(fd,(struct sockaddr *)&addr,sizeof(addr))<0) { close(fd); return -1; }
    uid_t uid; gid_t gid;
    if (getpeereid(fd,&uid,&gid) || uid!=getuid()) { close(fd); return -1; }
    return fd;
}
static BOOL sendJSON(int fd, id o) {
    NSMutableData *d=[json(o) mutableCopy]; [d appendBytes:"\n" length:1];
    NSUInteger sent=0;
    while (sent<d.length) {
        ssize_t n=write(fd,(char *)d.bytes+sent,d.length-sent);
        if (n<=0) return NO; sent+=(NSUInteger)n;
    }
    return YES;
}
static NSDictionary *receiveJSON(int fd) {
    NSMutableData *d=[NSMutableData data]; char c;
    while (d.length<65536) {
        if (read(fd,&c,1)!=1) return nil;
        if (c=='\n') { id o=parse(d); return [o isKindOfClass:NSDictionary.class]?o:nil; }
        [d appendBytes:&c length:1];
    }
    return nil;
}
static NSDictionary *rpc(NSDictionary *request) {
    int fd=connectSocket(); if (fd<0) return failure(@"Bridge is offline; run stream-deck start or /deck-connect.");
    NSDictionary *reply=sendJSON(fd,request)?receiveJSON(fd):nil; close(fd);
    return reply?:failure(@"Bridge did not return a valid response.");
}
static NSArray *enumerate(void) {
    NSMutableArray *out=[NSMutableArray array];
    struct hid_device_info *list=hid_enumerate(0x0fd9,0);
    for (struct hid_device_info *p=list;p;p=p->next) {
        const SDModel *m=SDModelForPID(p->product_id);
        NSString *serial=p->serial_number?[[NSString alloc] initWithBytes:p->serial_number
            length:wcslen(p->serial_number)*sizeof(wchar_t) encoding:NSUTF32LittleEndianStringEncoding]:@"";
        [out addObject:@{ @"path":@(p->path), @"pid":@(p->product_id), @"serial":serial?:@"",
            @"model":m?@(m->name):@"Unsupported (no writes)", @"supported":@(m!=NULL),
            @"keys":@(m?m->keys:0), @"dials":@(m?m->dials:0) }];
    }
    hid_free_enumeration(list); return out;
}
static NSArray *matchingDevices(NSArray *entries, NSString *serial) {
    NSMutableArray *matches=[NSMutableArray array]; NSMutableSet *paths=[NSMutableSet set];
    for (NSDictionary *entry in entries) {
        NSString *path=entry[@"path"];
        if (![entry[@"supported"] boolValue] || (serial.length && ![entry[@"serial"] isEqual:serial]) ||
            !path.length || [paths containsObject:path]) continue;
        [paths addObject:path]; [matches addObject:entry];
    }
    return matches;
}
// Draw at native scale and rotate before JPEG encoding; no Pillow or image tools.
static NSData *image(NSString *text, NSString *detail, NSColor *color, int width, int height, int rotation) {
    int w=(rotation==90)?height:width, h=(rotation==90)?width:height;
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h
        bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    NSAffineTransform *t=[NSAffineTransform transform];
    if (rotation==180) { [t translateXBy:width yBy:height]; [t rotateByDegrees:180]; }
    if (rotation==90) { [t translateXBy:height yBy:0]; [t rotateByDegrees:90]; }
    [t concat];
    [color setFill]; NSRectFill(NSMakeRect(0,0,width,height));
    CGFloat size=height==100&&width>200?20:MAX(9,width/(text.length>32?12.0:7.5));
    NSMutableParagraphStyle *style=[NSMutableParagraphStyle new]; style.alignment=NSTextAlignmentCenter;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:size], NSForegroundColorAttributeName:NSColor.whiteColor,NSParagraphStyleAttributeName:style};
    [text drawInRect:NSMakeRect(3,height*0.35,width-6,height*0.58) withAttributes:attrs];
    NSMutableDictionary *small=[attrs mutableCopy]; small[NSFontAttributeName]=[NSFont systemFontOfSize:size*0.68];
    [detail drawInRect:NSMakeRect(3,4,width-6,height*0.3) withAttributes:small];
    [NSGraphicsContext restoreGraphicsState];
    return [bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@0.80}];
}
static BOOL textFits(NSString *text, int width, int height) {
    CGFloat size=height==100&&width>200?20:MAX(9,width/(text.length>32?12.0:7.5));
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:size]};
    NSRect bounds=[text boundingRectWithSize:NSMakeSize(width-6,CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:attrs];
    return ceil(bounds.size.height)<=floor(height*0.58);
}
static BOOL permissionFits(const SDModel *m, NSString *summary) {
    if (!m) return NO;
    if (m->touchWidth && textFits(summary,m->touchWidth,100)) return YES;
    for (NSUInteger offset=0;offset<summary.length;offset+=60) {
        NSString *chunk=[summary substringWithRange:NSMakeRange(offset,MIN(60,summary.length-offset))];
        if (!textFits(chunk,m->pixels,m->pixels)) return NO;
    }
    return YES;
}

@interface Bridge : NSObject {
    hid_device *device;
    const SDModel *model;
    BOOL simulation, permissions, dirty;
    NSString *serialFilter, *selected, *errorText, *hardwareSerial;
    NSMutableDictionary<NSString *,NSMutableDictionary *> *sessions;
    NSMutableDictionary<NSString *,NSMutableArray *> *actions;
    NSMutableDictionary<NSString *,NSMutableDictionary *> *requests;
    NSArray *pages;
    NSInteger page, brightness, choice, displayedPage, displayedChoice;
    NSMutableDictionary *held;
    NSMutableSet<NSNumber *> *physicalKeys;
    NSString *displayedRequest, *displayedSession;
    BOOL displayValid, permissionArmed;
    NSMutableDictionary<NSNumber *,NSData *> *lastImages;
    double lastProbe, lastPaint, pulse;
    NSUInteger written;
}
- (instancetype)initWithSimulation:(BOOL)sim permissions:(BOOL)perms serial:(NSString *)serial;
- (NSDictionary *)handle:(NSDictionary *)message;
- (void)tick;
- (void)finish;
@end

@implementation Bridge
- (instancetype)initWithSimulation:(BOOL)sim permissions:(BOOL)perms serial:(NSString *)serial {
    if ((self=[super init])) {
        simulation=sim; permissions=perms; serialFilter=serial; dirty=YES; brightness=30;
        sessions=[NSMutableDictionary dictionary]; actions=[NSMutableDictionary dictionary];
        requests=[NSMutableDictionary dictionary]; held=[NSMutableDictionary dictionary]; lastImages=[NSMutableDictionary dictionary];
        physicalKeys=[NSMutableSet set];
        id config=parse([NSData dataWithContentsOfFile:[rootPath() stringByAppendingPathComponent:@"profiles/default.json"]]);
        pages=[config isKindOfClass:NSDictionary.class]?config[@"pages"]:nil;
        if (![pages isKindOfClass:NSArray.class] || !pages.count || pages.count>32) return nil;
        for (id p in pages) {
            if (![p isKindOfClass:NSDictionary.class] || ![p[@"name"] isKindOfClass:NSString.class] ||
                ![p[@"actions"] isKindOfClass:NSArray.class] || ![p[@"actions"] count] || [p[@"actions"] count]>64) return nil;
            for (id a in p[@"actions"]) if (![a isKindOfClass:NSDictionary.class] ||
                ![a[@"label"] isKindOfClass:NSString.class] || ![a[@"text"] isKindOfClass:NSString.class] ||
                [a[@"label"] length]>32 || [a[@"text"] length]>4000) return nil;
        }
        if (sim) model=SDModelForPID(0x0084);
    }
    return self;
}
- (NSArray *)sessionIDs { return [[sessions allKeys] sortedArrayUsingSelector:@selector(compare:)]; }
- (NSMutableDictionary *)active { return selected?sessions[selected]:nil; }
- (NSMutableDictionary *)pending {
    for (NSMutableDictionary *r in requests.allValues)
        if ([r[@"session_id"] isEqual:selected] && !r[@"result"] && [r[@"expires"] doubleValue]>now()) return r;
    return nil;
}
- (void)invalidatePermissionFrame {
    displayValid=NO; permissionArmed=NO; dirty=YES;
    // Keep physical levels: a still-held button cannot become a fresh press.
    for (int key=0;key<36;key++) [held removeObjectForKey:[@(key) stringValue]];
}
- (void)selectSession:(NSString *)sid {
    if (![selected isEqual:sid]) [self invalidatePermissionFrame];
    selected=sid; dirty=YES;
}
- (void)cycleSession:(NSInteger)delta {
    NSArray *ids=[self sessionIDs]; if (!ids.count) { [self selectSession:nil]; return; }
    NSInteger current=[ids indexOfObject:selected?:@""];
    if (current==NSNotFound) current=0;
    [self selectSession:ids[(current+delta%((NSInteger)ids.count)+(NSInteger)ids.count)%((NSInteger)ids.count)]];
}
- (BOOL)frameCurrent {
    NSDictionary *p=[self pending];
    return displayValid && [displayedSession isEqual:selected?:@""] &&
        [displayedRequest isEqual:p[@"id"]?:@""] && (p || (displayedPage==page && displayedChoice==choice));
}
- (void)queue:(NSString *)kind text:(NSString *)text {
    if (![self frameCurrent] || [self pending]) return;
    NSMutableDictionary *s=[self active];
    if (![s[@"mod"] boolValue] || now()-[s[@"heartbeat"] doubleValue]>8) { errorText=@"Select a live Mod session"; dirty=YES; return; }
    if (!actions[selected]) actions[selected]=[NSMutableArray array];
    if (actions[selected].count>=8) return;
    NSString *turn=clip(s[@"turn_id"],128);
    if ([kind isEqual:@"abort"] && !turn.length) return;
    [actions[selected] addObject:@{ @"id":NSUUID.UUID.UUIDString, @"kind":kind,
        @"text":text?:@"", @"expires":@(now()+5), @"session_id":selected, @"turn_id":turn }];
}
- (void)key:(NSInteger)key down:(BOOL)down {
    if (!model || key<0 || key>=model->keys) return;
    NSString *k=[@(key) stringValue];
    BOOL wasDown=[physicalKeys containsObject:@(key)];
    if (down) [physicalKeys addObject:@(key)]; else [physicalKeys removeObject:@(key)];
    if (wasDown==down) return;
    NSMutableDictionary *p=[self pending];
    if (![self frameCurrent] || (p && !permissionArmed)) { [held removeObjectForKey:k]; return; }
    if (down) {
        if (held[k]) return;
        held[k]=@{ @"at":@(now()), @"request":p[@"id"]?:@"", @"session":selected?:@"" };
        if (!p) {
            if (key==0) {
                for (NSString *sid in [self sessionIDs]) if ([sessions[sid][@"status"] isEqual:@"waiting"]) { [self selectSession:sid]; return; }
            } else if (key==1) [self cycleSession:1];
            else if (key==2) { page=(page+1)%pages.count; dirty=YES; }
            else if (key==3) [self queue:@"abort" text:nil];
            else {
                NSArray *items=pages[page][@"actions"];
                if ((NSUInteger)(key-4)<items.count) [self queue:@"fill" text:items[key-4][@"text"]];
                else {
                    NSArray *ids=[self sessionIDs]; NSInteger index=key-4-items.count;
                    if (index>=0 && index<(NSInteger)ids.count) [self selectSession:ids[index]];
                }
            }
        }
        return;
    }
    NSDictionary *press=held[k]; [held removeObjectForKey:k];
    // A release may decide only the request and session visible at its key-down.
    if (!press || !p || ![press[@"request"] isEqual:p[@"id"]] || ![press[@"session"] isEqual:selected]) return;
    if (key==0 && now()-[press[@"at"] doubleValue]>=0.7) p[@"result"]=@"allow";
    else if (key==1) p[@"result"]=@"deny";
    else if (key==2) p[@"result"]=@"defer";
    dirty=YES;
}
- (void)input:(NSDictionary *)event {
    NSString *kind=event[@"kind"]; NSArray *values=event[@"values"];
    if ([kind isEqual:@"keys"]) {
        for (NSUInteger i=0;i<values.count;i++) [self key:i down:[values[i] boolValue]];
        // A frame presented while any button was held must see an all-up report
        // before any permission key can be armed.
        NSDictionary *p=[self pending];
        if (p && displayValid && [displayedRequest isEqual:p[@"id"]] &&
            [displayedSession isEqual:selected] && !physicalKeys.count) permissionArmed=YES;
    }
    if ([kind isEqual:@"turn"]) for (NSUInteger i=0;i<values.count;i++) {
        NSInteger delta=[values[i] integerValue]; if (!delta) continue;
        if (i==0) [self cycleSession:delta];
        else if (i==1) { page=(page+delta%((NSInteger)pages.count)+(NSInteger)pages.count)%((NSInteger)pages.count); dirty=YES; }
        else if (i==2) { brightness=MAX(0,MIN(100,brightness+delta*5)); [self setBrightness]; }
        else { NSInteger count=[pages[page][@"actions"] count]; choice=(choice+delta%count+count)%count; dirty=YES; }
    }
    if ([kind isEqual:@"push"]) for (NSUInteger i=0;i<values.count;i++) {
        NSString *k=[NSString stringWithFormat:@"dial-%lu",(unsigned long)i];
        if (![values[i] boolValue]) { [held removeObjectForKey:k]; continue; }
        if (held[k]) continue; held[k]=@YES;
        if (i>=3) { NSArray *items=pages[page][@"actions"]; [self queue:@"fill" text:items[choice%items.count][@"text"]]; }
        if (i==0) [self cycleSession:1];
        if (i==1) { page=(page+1)%pages.count; dirty=YES; }
    }
    if ([kind isEqual:@"touch"]) {
        if ([event[@"gesture"] intValue]==3) { page=(page+1)%pages.count; dirty=YES; }
        else if ([event[@"x"] intValue]<model->touchWidth/2) [self cycleSession:1];
        else { page=(page+1)%pages.count; dirty=YES; }
    }
}
- (void)setBrightness {
    if (!device) return;
    unsigned char report[32]={3,8,(unsigned char)brightness};
    if (hid_send_feature_report(device,report,sizeof(report))<0) { errorText=@"Brightness write failed"; dirty=YES; }
}
- (void)disconnect {
    if (device) hid_close(device); device=NULL; if (!simulation) model=NULL;
    [held removeAllObjects]; [lastImages removeAllObjects]; dirty=YES;
    [physicalKeys removeAllObjects]; [self invalidatePermissionFrame]; displayedRequest=nil; displayedSession=nil;
    for (NSMutableDictionary *r in requests.allValues) if (!r[@"result"]) r[@"result"]=@"defer";
}
- (void)probe {
    if (simulation || device || now()-lastProbe<2) return; lastProbe=now();
    NSArray *found=matchingDevices(enumerate(),serialFilter);
    if (found.count!=1) { errorText=found.count?@"Multiple decks: start --serial SERIAL":@"No supported deck connected"; return; }
    NSDictionary *info=found[0];
    // Seize explicitly: competing software must not interleave image reports.
    hid_darwin_set_open_exclusive(1);
    device=hid_open_path([info[@"path"] UTF8String]);
    if (!device) { errorText=@"Cannot open USB HID; check macOS Input Monitoring and exclusive ownership"; return; }
    hid_set_nonblocking(device,1); model=SDModelForPID([info[@"pid"] unsignedShortValue]);
    hardwareSerial=info[@"serial"]; errorText=@""; dirty=YES; [self setBrightness];
}
- (NSDictionary *)status {
    NSMutableArray *ss=[NSMutableArray array];
    for (NSString *sid in [self sessionIDs]) {
        NSMutableDictionary *s=[sessions[sid] mutableCopy]; [s removeObjectForKey:@"heartbeat"];
        s[@"session_id"]=sid; [ss addObject:s];
    }
    NSMutableDictionary *p=[[self pending] mutableCopy]; [p removeObjectForKey:@"result"];
    return @{ @"ok":@YES, @"connected":@(device!=NULL), @"simulation":@(simulation), @"permissions":@(permissions),
        @"model":model?@(model->name):@"none", @"serial":hardwareSerial?:@"", @"selected":selected?:@"",
        @"page":pages[page][@"name"], @"brightness":@(brightness), @"sessions":ss,
        @"pending":p?:@{}, @"error":errorText?:@"", @"reports_written":@(written),
        @"displayed_request":displayedRequest?:@"", @"displayed_session":displayedSession?:@"",
        @"display_current":@([self frameCurrent]),
        @"permission_armed":@(p && permissionArmed && displayValid &&
            [displayedRequest isEqual:p[@"id"]] && [displayedSession isEqual:selected]) };
}
- (NSDictionary *)handle:(NSDictionary *)m {
    NSString *op=m[@"op"];
    if (![op isKindOfClass:NSString.class]) return failure(@"Missing operation");
    if ([op isEqual:@"status"]) return [self status];
    if ([op isEqual:@"stop"]) { running=0; return @{ @"ok":@YES }; }
    if ([op isEqual:@"event"] || [op isEqual:@"exchange"]) {
        NSString *sid=clip(m[@"session_id"],128); if (!sid.length) return failure(@"Missing session_id");
        if ([m[@"event"] isEqual:@"SessionEnd"]) {
            [sessions removeObjectForKey:sid]; [actions removeObjectForKey:sid];
            for (NSMutableDictionary *r in requests.allValues) if ([r[@"session_id"] isEqual:sid]) r[@"result"]=@"defer";
            if ([selected isEqual:sid]) { [self selectSession:nil]; [self cycleSession:0]; } dirty=YES;
            return @{ @"ok":@YES };
        }
        if (!sessions[sid] && sessions.count>=64) return failure(@"Session limit reached");
        NSMutableDictionary *s=sessions[sid]?:[NSMutableDictionary dictionaryWithDictionary:@{ @"status":@"idle" }];
        sessions[sid]=s; s[@"seen"]=@(now());
        if ([m[@"cwd"] isKindOfClass:NSString.class]) s[@"project"]=clip([m[@"cwd"] lastPathComponent],40);
        if ([m[@"mod"] boolValue]) {
            s[@"mod"]=@YES; s[@"heartbeat"]=@(now()); s[@"turn_id"]=clip(m[@"turn_id"],128);
        }
        if (m[@"usage"] && [m[@"usage"] isKindOfClass:NSDictionary.class]) {
            NSDictionary *u=m[@"usage"];
            s[@"context"]=@([u[@"context"] isKindOfClass:NSNumber.class]?[u[@"context"] doubleValue]:-1);
            s[@"cost"]=@([u[@"cost"] isKindOfClass:NSNumber.class]?[u[@"cost"] doubleValue]:0);
        }
        NSDictionary *states=@{ @"SessionStart":@"idle", @"UserPromptSubmit":@"working", @"PreToolUse":@"working",
            @"PostToolUse":@"working", @"PostToolUseFailure":@"error", @"PermissionRequest":@"waiting",
            @"Notification":@"waiting", @"Stop":@"done", @"StopFailure":@"error", @"PreCompact":@"compacting", @"PostCompact":@"working" };
        NSString *state=states[clip(m[@"event"],40)]; if (state) { s[@"status"]=state; dirty=YES; }
        if (!selected || !sessions[selected]) [self selectSession:sid];
        NSMutableArray *ready=[NSMutableArray array];
        if ([op isEqual:@"exchange"]) {
            for (NSDictionary *a in actions[sid]) if ([a[@"expires"] doubleValue]>now()) [ready addObject:a];
            [actions removeObjectForKey:sid];
        }
        return @{ @"ok":@YES, @"actions":ready, @"status":[self status] };
    }
    if ([op isEqual:@"select"]) {
        NSString *sid=clip(m[@"session_id"],128);
        if (!sessions[sid]) return failure(@"Unknown session"); [self selectSession:sid]; return [self status];
    }
    if ([op isEqual:@"permission"]) {
        if (!permissions || (!device && !simulation)) return @{ @"ok":@YES, @"result":@"defer" };
        NSString *sid=clip(m[@"session_id"],128);
        if (!sessions[sid]) return @{ @"ok":@YES, @"result":@"defer" };
        // Don't offer an allow button for a request the display cannot describe.
        if (![m[@"summary"] isKindOfClass:NSString.class] || ![m[@"summary"] length] || [m[@"summary"] length]>240)
            return @{ @"ok":@YES, @"result":@"defer" };
        if (!permissionFits(model,m[@"summary"])) return @{ @"ok":@YES, @"result":@"defer" };
        for (NSDictionary *r in requests.allValues) if ([r[@"session_id"] isEqual:sid] && !r[@"result"])
            return @{ @"ok":@YES, @"result":@"defer" }; // never replace a visible request
        if (requests.count>=64) return @{ @"ok":@YES, @"result":@"defer" };
        NSString *rid=NSUUID.UUID.UUIDString;
        requests[rid]=[@{ @"id":rid, @"session_id":sid, @"tool":clip(m[@"tool"],40),
            @"summary":m[@"summary"], @"expires":@(now()+25) } mutableCopy];
        if ([selected isEqual:sid]) [self invalidatePermissionFrame];
        sessions[sid][@"status"]=@"waiting"; dirty=YES;
        return @{ @"ok":@YES, @"id":rid };
    }
    if ([op isEqual:@"decision"]) {
        NSString *rid=clip(m[@"id"],128); NSMutableDictionary *r=requests[rid];
        if (!r) return @{ @"ok":@YES, @"result":@"defer" };
        if (r[@"result"] || [r[@"expires"] doubleValue]<now()) {
            NSString *result=r[@"result"]?:@"defer"; [requests removeObjectForKey:rid]; dirty=YES;
            return @{ @"ok":@YES, @"result":result };
        }
        return @{ @"ok":@YES, @"result":@"pending" };
    }
    if ([op isEqual:@"input"]) {
        if (!simulation) return failure(@"Synthetic input is available only in --simulate mode");
        if (![m[@"report"] isKindOfClass:NSArray.class] || [m[@"report"] count]>1024) return failure(@"Invalid report");
        NSMutableData *d=[NSMutableData data];
        for (id value in m[@"report"]) {
            if (![value isKindOfClass:NSNumber.class]) return failure(@"Invalid report byte");
            unsigned char c=[value unsignedCharValue]; [d appendBytes:&c length:1];
        }
        [self input:SDDecode(model,d)]; return [self status];
    }
    return failure(@"Unknown operation");
}
- (BOOL)writeImage:(NSData *)jpeg key:(int)key touch:(BOOL)touch {
    NSNumber *cacheKey=@(touch?-1:key);
    if ([lastImages[cacheKey] isEqual:jpeg]) return YES;
    for (NSData *report in SDImageReports(jpeg,key,touch?model->touchWidth:0,model->rotation==90)) {
        if (device && hid_write(device,report.bytes,report.length)!=(int)report.length) {
            errorText=@"USB image write failed; reconnecting"; [self disconnect]; return NO;
        }
        written++;
    }
    lastImages[cacheKey]=jpeg; return YES;
}
- (void)syncControlLevels:(NSDictionary *)event {
    NSArray *values=event[@"values"];
    if ([event[@"kind"] isEqual:@"keys"]) {
        [physicalKeys removeAllObjects];
        for (NSUInteger key=0;key<values.count;key++) if ([values[key] boolValue]) [physicalKeys addObject:@(key)];
    } else if ([event[@"kind"] isEqual:@"push"]) {
        for (NSUInteger dial=0;dial<values.count;dial++) {
            NSString *key=[NSString stringWithFormat:@"dial-%lu",(unsigned long)dial];
            if ([values[dial] boolValue]) held[key]=@YES; else [held removeObjectForKey:key];
        }
    }
}
- (BOOL)discardQueuedInput {
    if (!device) return YES;
    unsigned char buf[1024];
    // Input queued during painting belongs to the previous display generation.
    // Track its final key levels but never dispatch its controls or decisions.
    for (int i=0;i<256;i++) {
        int n=hid_read_timeout(device,buf,sizeof(buf),0);
        if (n<0) { [self disconnect]; return NO; }
        if (!n) return YES;
        [self syncControlLevels:SDDecode(model,[NSData dataWithBytes:buf length:n])];
    }
    return NO; // A flooded queue never arms permissions.
}
- (void)paint {
    if (!model || now()-lastPaint<0.2 || (!dirty && now()-pulse<1)) return;
    lastPaint=now(); pulse=now(); dirty=NO;
    NSMutableDictionary *s=[self active], *p=[self pending];
    NSString *requestID=p[@"id"]?:@"", *sessionID=selected?:@"";
    BOOL frameChanged=![self frameCurrent];
    if (frameChanged) [self invalidatePermissionFrame];
    NSString *state=s[@"status"]?:@"offline";
    NSColor *color=[NSColor colorWithSRGBRed:0.12 green:0.2 blue:0.28 alpha:1];
    if ([state isEqual:@"working"]) color=[NSColor colorWithSRGBRed:0.1 green:0.3 blue:0.5 alpha:1];
    if ([state isEqual:@"done"]) color=[NSColor colorWithSRGBRed:0.1 green:0.4 blue:0.25 alpha:1];
    if ([state isEqual:@"waiting"] || p) color=[NSColor colorWithSRGBRed:0.6 green:0.33 blue:0.04 alpha:1];
    if ([state isEqual:@"error"]) color=[NSColor colorWithSRGBRed:0.6 green:0.12 blue:0.1 alpha:1];
    NSArray *items=pages[page][@"actions"];
    for (int key=0;model && key<model->keys;key++) {
        NSString *title=@"", *detail=@"";
        if (p) {
            NSArray *labels=@[@"HOLD TO\nALLOW",@"DENY",@"TERMINAL"];
            if (key<3) { title=labels[key]; detail=key==0?@"0.7 seconds":@"this request"; }
            else if (key==3) { title=p[@"tool"]; detail=[selected substringFromIndex:MAX(0,(NSInteger)selected.length-8)]; }
            else if (key>=4 && key<8) {
                NSString *summary=p[@"summary"]; NSUInteger offset=(key-4)*60;
                if (offset<summary.length) title=[summary substringWithRange:NSMakeRange(offset,MIN(60,summary.length-offset))];
            }
        } else if (key==0) { title=[state uppercaseString]; detail=s[@"project"]?:@"start Claude"; }
        else if (key==1) { title=@"SESSION"; detail=s[@"project"]?:@"none"; }
        else if (key==2) { title=@"PAGE"; detail=pages[page][@"name"]; }
        else if (key==3) { title=@"STOP"; detail=@"selected turn"; }
        else if ((NSUInteger)(key-4)<items.count) { title=items[key-4][@"label"]; detail=@"draft prompt"; }
        else {
            NSArray *ids=[self sessionIDs]; NSInteger index=key-4-items.count;
            if (index>=0 && index<(NSInteger)ids.count) { title=sessions[ids[index]][@"project"]?:@"Claude"; detail=sessions[ids[index]][@"status"]; }
        }
        NSData *jpeg=image(title,detail,color,model->pixels,model->pixels,model->rotation);
        if (![self writeImage:jpeg key:key touch:NO]) return;
    }
    if (model && model->touchWidth) {
        NSString *context=s[@"context"] && [s[@"context"] doubleValue]>=0?[NSString stringWithFormat:@"%.0f%%",[s[@"context"] doubleValue]]:@"unknown";
        NSString *label=p?p[@"summary"]:[NSString stringWithFormat:@"%@ | %@ | %@ | context %@",s[@"project"]?:@"No session",state,pages[page][@"name"],context];
        NSString *detail=[NSString stringWithFormat:@"Dials: session / page / light / prompt | %@",items[choice%items.count][@"label"]];
        if (![self writeImage:image(label,detail,color,model->touchWidth,100,model->rotation==90?90:0) key:0 touch:YES]) return;
    }
    if (frameChanged) {
        BOOL drained=[self discardQueuedInput];
        if (!model) return;
        displayedRequest=requestID; displayedSession=sessionID; displayValid=drained;
        displayedPage=page; displayedChoice=choice;
        permissionArmed=p && drained && !physicalKeys.count;
        dirty=!drained;
    }
}
- (void)tick {
    [self probe];
    if (device) {
        unsigned char buf[1024];
        for (int i=0;i<32;i++) {
            int n=hid_read_timeout(device,buf,sizeof(buf),0);
            if (n<0) { [self disconnect]; break; }
            if (n==0) break;
            [self input:SDDecode(model,[NSData dataWithBytes:buf length:n])];
        }
    }
    for (NSString *sid in sessions.allKeys) if ([sessions[sid][@"mod"] boolValue] && now()-[sessions[sid][@"heartbeat"] doubleValue]>60) {
        [sessions removeObjectForKey:sid]; [actions removeObjectForKey:sid]; dirty=YES;
    }
    if (selected && !sessions[selected]) { [self selectSession:nil]; [self cycleSession:0]; }
    for (NSString *rid in requests.allKeys) if (now()-[requests[rid][@"expires"] doubleValue]>10) [requests removeObjectForKey:rid];
    [self paint];
}
- (void)finish {
    if (device) { unsigned char reset[32]={3,2}; hid_send_feature_report(device,reset,32); }
    [self disconnect];
}
@end

static int serve(BOOL sim, BOOL permissions, NSString *serial) {
    if (!privateDirectory()) { printJSON(failure(@"State directory must be a real directory owned by you with mode 0700")); return 1; }
    int lock=open([[dataPath() stringByAppendingPathComponent:@"bridge.lock"] fileSystemRepresentation],O_CREAT|O_RDWR|O_NOFOLLOW,0600);
    if (lock<0 || flock(lock,LOCK_EX|LOCK_NB)<0) { if(lock>=0) close(lock); return 1; }
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    if (strlen(socketPath().fileSystemRepresentation)>=sizeof(addr.sun_path)) { printJSON(failure(@"State directory path is too long for a Unix socket")); close(lock); return 1; }
    strlcpy(addr.sun_path,socketPath().fileSystemRepresentation,sizeof(addr.sun_path));
    int listener=socket(AF_UNIX,SOCK_STREAM,0); unlink(addr.sun_path);
    if (listener<0 || bind(listener,(struct sockaddr *)&addr,sizeof(addr))<0 || listen(listener,16)<0) {
        if(listener>=0) close(listener); close(lock); return 1;
    }
    chmod(addr.sun_path,0600);
    Bridge *bridge=[[Bridge alloc] initWithSimulation:sim permissions:permissions serial:serial];
    if (!bridge) { close(listener); unlink(addr.sun_path); close(lock); return 1; }
    signal(SIGTERM,stopSignal); signal(SIGINT,stopSignal); signal(SIGPIPE,SIG_IGN);
    while (running) @autoreleasepool {
        struct pollfd p={.fd=listener,.events=POLLIN};
        if (poll(&p,1,20)>0 && (p.revents&POLLIN)) {
            int fd=accept(listener,NULL,NULL);
            if (fd>=0) {
                uid_t uid; gid_t gid; struct timeval tv={.tv_sec=1};
                setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv));
                setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tv,sizeof(tv));
                if (!getpeereid(fd,&uid,&gid) && uid==getuid()) {
                    NSDictionary *m=receiveJSON(fd); sendJSON(fd,m?[bridge handle:m]:failure(@"Invalid JSON request"));
                }
                close(fd);
            }
        }
        [bridge tick];
    }
    [bridge finish]; close(listener); unlink(addr.sun_path); close(lock); return 0;
}
static int start(NSArray<NSString *> *args) {
    if ([rpc(@{@"op":@"status"})[@"ok"] boolValue]) { printJSON(failure(@"Bridge is already running; stop it before changing options")); return 1; }
    if (!privateDirectory()) { printJSON(failure(@"Unsafe state directory")); return 1; }
    pid_t pid=fork(); if (pid<0) return 1;
    if (pid==0) {
        setsid(); int null=open("/dev/null",O_RDWR);
        int log=open([[dataPath() stringByAppendingPathComponent:@"bridge.log"] fileSystemRepresentation],O_CREAT|O_WRONLY|O_APPEND|O_NOFOLLOW,0600);
        dup2(null,STDIN_FILENO); dup2(log>=0?log:null,STDOUT_FILENO); dup2(log>=0?log:null,STDERR_FILENO);
        if(null>2) close(null); if(log>2) close(log);
        NSMutableArray *argv=[NSMutableArray arrayWithObjects:NSBundle.mainBundle.executablePath,@"serve",nil];
        if (args.count>2) [argv addObjectsFromArray:[args subarrayWithRange:NSMakeRange(2,args.count-2)]];
        char **cargs=calloc(argv.count+1,sizeof(char *));
        for (NSUInteger i=0;i<argv.count;i++) cargs[i]=strdup([argv[i] UTF8String]);
        execv(cargs[0],cargs); _exit(127);
    }
    for (int i=0;i<40;i++) { usleep(50000); NSDictionary *s=rpc(@{@"op":@"status"}); if ([s[@"ok"] boolValue]) { printJSON(s); return 0; } }
    printJSON(failure(@"Bridge failed to start; inspect bridge.log in the state directory")); return 1;
}
static int hook(void) {
    // Bound stdin before parsing: tool results/transcripts must never be retained.
    NSMutableData *d=[NSMutableData data]; unsigned char buf[4096]; ssize_t n;
    while ((n=read(STDIN_FILENO,buf,sizeof(buf)))>0) {
        if (d.length+(NSUInteger)n>1024*1024) { printJSON(@{}); return 0; }
        [d appendBytes:buf length:(NSUInteger)n];
    }
    id input=parse(d); if (![input isKindOfClass:NSDictionary.class] || input[@"agent_id"]) { printJSON(@{}); return 0; }
    NSString *event=clip(input[@"hook_event_name"],40), *sid=clip(input[@"session_id"],128);
    if (!sid.length) { printJSON(@{}); return 0; }
    NSDictionary *eventReply=rpc(@{@"op":@"event",@"event":event,@"session_id":sid,@"cwd":clip(input[@"cwd"],4096)});
    if (![eventReply[@"ok"] boolValue] || ![event isEqual:@"PermissionRequest"]) { printJSON(@{}); return 0; }
    NSData *toolInput=json([input[@"tool_input"] isKindOfClass:NSDictionary.class]?input[@"tool_input"]:@{});
    NSString *summary=[[NSString alloc] initWithData:toolInput encoding:NSUTF8StringEncoding];
    NSDictionary *request=rpc(@{@"op":@"permission",@"session_id":sid,@"tool":clip(input[@"tool_name"],40),@"summary":summary?:@""});
    NSString *rid=request[@"id"];
    if (![rid isKindOfClass:NSString.class]) { printJSON(@{}); return 0; }
    for (int i=0;i<260;i++) {
        usleep(100000);
        NSDictionary *result=rpc(@{@"op":@"decision",@"id":rid});
        NSString *decision=result[@"result"];
        if ([decision isEqual:@"allow"] || [decision isEqual:@"deny"]) {
            NSMutableDictionary *v=[@{@"behavior":decision} mutableCopy];
            if ([decision isEqual:@"deny"]) v[@"message"]=@"Denied on the Stream Deck for this request.";
            printJSON(@{@"hookSpecificOutput":@{@"hookEventName":@"PermissionRequest",@"decision":v}}); return 0;
        }
        if (![decision isEqual:@"pending"]) break;
    }
    printJSON(@{}); return 0;
}
int main(int argc, const char *argv[]) { @autoreleasepool {
    signal(SIGPIPE,SIG_IGN); umask(0077); hid_init();
    NSMutableArray *args=[NSMutableArray array]; for (int i=0;i<argc;i++) [args addObject:@(argv[i])];
    NSString *cmd=argc>1?args[1]:@"help";
    if ([cmd isEqual:@"start"] || [cmd isEqual:@"serve"]) {
        for (NSUInteger j=2;j<args.count;j++) {
            if ([args[j] isEqual:@"--simulate"] || [args[j] isEqual:@"--permissions"]) continue;
            if ([args[j] isEqual:@"--serial"] && j+1<args.count && [args[j+1] length] &&
                [args[j+1] length]<=64 && ![args[j+1] hasPrefix:@"--"]) { j++; continue; }
            printJSON(failure(@"Usage: start|serve [--simulate] [--permissions] [--serial SERIAL]")); return 1;
        }
    }
    BOOL sim=[args containsObject:@"--simulate"], perms=[args containsObject:@"--permissions"];
    NSString *serial=@""; NSUInteger i=[args indexOfObject:@"--serial"]; if(i!=NSNotFound && i+1<args.count) serial=args[i+1];
    if ([cmd isEqual:@"serve"]) return serve(sim,perms,serial);
    if ([cmd isEqual:@"start"]) return start(args);
    if ([cmd isEqual:@"devices"]) { printJSON(enumerate()); return 0; }
    if ([cmd isEqual:@"hook"]) return hook();
    if ([cmd isEqual:@"rpc"] && argc==3) {
        id request=parse([args[2] dataUsingEncoding:NSUTF8StringEncoding]);
        NSDictionary *r=[request isKindOfClass:NSDictionary.class]?rpc(request):failure(@"Expected JSON object");
        printJSON(r); return [r[@"ok"] boolValue]?0:1;
    }
    if ([cmd isEqual:@"status"] || [cmd isEqual:@"stop"]) {
        NSDictionary *r=rpc(@{@"op":cmd}); printJSON(r); return [r[@"ok"] boolValue]?0:1;
    }
    if ([cmd isEqual:@"probe"]) {
        NSArray *found=enumerate(); NSMutableArray *out=[NSMutableArray array];
        hid_darwin_set_open_exclusive(0);
        for (NSDictionary *info in found) {
            if (![info[@"supported"] boolValue]) continue;
            hid_device *dev=hid_open_path([info[@"path"] UTF8String]);
            unsigned char serialReport[32]={6}, firmware[32]={5};
            int a=dev?hid_get_feature_report(dev,serialReport,sizeof(serialReport)):-1;
            int b=dev?hid_get_feature_report(dev,firmware,sizeof(firmware)):-1;
            [out addObject:@{@"model":info[@"model"],@"pid":info[@"pid"],@"opened":@(dev!=NULL),@"serial_report_bytes":@(a),@"firmware_report_bytes":@(b)}];
            if(dev) hid_close(dev);
        }
        printJSON(out); return 0;
    }
    puts("stream-deck start [--simulate] [--permissions] [--serial SERIAL]\nstream-deck serve [same options] | status | stop | devices | probe | hook | rpc JSON\nmacOS 12+, no Elgato software or external runtime. See the plugin README.");
    return [cmd isEqual:@"help"]?0:1;
} }
