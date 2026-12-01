// Exercise the actual private production layout predicate, not a copy of it.
#define main stream_deck_program_main
#import "../src/bridge.m"
#undef main
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); return 1; } } while(0)
static void feedKey(Bridge *bridge, int key, BOOL down) {
    unsigned char report[12]={1,0,8,0}; if (down) report[4+key]=1;
    [bridge input:SDDecode(SDModelForPID(0x84),[NSData dataWithBytes:report length:sizeof(report)])];
}
static NSString *request(Bridge *bridge) {
    return [bridge handle:@{@"op":@"permission",@"session_id":@"a",@"tool":@"Bash",@"summary":@"{\"command\":\"git status\"}"}][@"id"];
}
static NSString *decision(Bridge *bridge, NSString *rid) {
    return [bridge handle:@{@"op":@"decision",@"id":rid}][@"result"];
}
int main(void) { @autoreleasepool {
    const SDModel *small=SDModelForPID(0x80), *plus=SDModelForPID(0x84), *xl=SDModelForPID(0xc6);
    CHECK(permissionFits(small,@"{\"command\":\"git status\"}"));
    NSString *wide=[@"" stringByPaddingToLength:240 withString:@"Ｗ" startingAtIndex:0];
    CHECK(!permissionFits(small,wide));
    CHECK(!permissionFits(plus,wide));
    CHECK(!permissionFits(xl,wide));
    CHECK(permissionFits(xl,@"{\"command\":\"git diff --stat\"}"));
    puts("permission layout: complete input must fit keys or the strip; clipped wide-character summaries defer");
    NSDictionary *first=@{@"path":@"device-a",@"serial":@"S",@"supported":@YES};
    NSArray *devices=@[first, first, @{@"path":@"device-b",@"serial":@"T",@"supported":@YES},
        @{@"path":@"unsupported",@"serial":@"S",@"supported":@NO}];
    CHECK(matchingDevices(devices,@"").count==2);
    CHECK(matchingDevices(devices,@"S").count==1);
    CHECK(matchingDevices(devices,@"T").count==1);
    CHECK(matchingDevices(devices,@"missing").count==0);
    puts("device selection: duplicate usage records count as one path, distinct decks still require selection");

    Bridge *bridge=[[Bridge alloc] initWithSimulation:YES permissions:YES serial:@""];
    CHECK(bridge!=nil);
    [bridge handle:@{@"op":@"exchange",@"session_id":@"a",@"mod":@YES}];
    [bridge handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES}];
    [bridge tick]; // Complete the initial normal control frame.
    NSString *rid=request(bridge); CHECK(rid.length);
    feedKey(bridge,1,YES); feedKey(bridge,1,NO); // SESSION-labelled key before repaint.
    CHECK([decision(bridge,rid) isEqual:@"pending"]);
    usleep(250000); [bridge tick];
    CHECK([[bridge handle:@{@"op":@"status"}][@"permission_armed"] boolValue]);
    feedKey(bridge,1,YES); feedKey(bridge,1,NO);
    CHECK([decision(bridge,rid) isEqual:@"deny"]);

    rid=request(bridge);
    feedKey(bridge,0,YES); // Hold began before this permission frame was written.
    usleep(750000); [bridge tick];
    CHECK(![[bridge handle:@{@"op":@"status"}][@"permission_armed"] boolValue]);
    feedKey(bridge,0,NO);
    CHECK([decision(bridge,rid) isEqual:@"pending"]);
    CHECK([[bridge handle:@{@"op":@"status"}][@"permission_armed"] boolValue]);
    feedKey(bridge,0,YES); usleep(750000); feedKey(bridge,0,NO);
    CHECK([decision(bridge,rid) isEqual:@"allow"]);

    rid=request(bridge); usleep(250000); [bridge tick];
    feedKey(bridge,0,YES);
    [bridge handle:@{@"op":@"select",@"session_id":@"b"}];
    [bridge handle:@{@"op":@"select",@"session_id":@"a"}];
    usleep(750000); feedKey(bridge,0,NO);
    CHECK([decision(bridge,rid) isEqual:@"pending"]);
    puts("permission display: no pre-frame denial/approval, fresh press after all-up, session changes invalidate holds");

    Bridge *controls=[[Bridge alloc] initWithSimulation:YES permissions:NO serial:@""];
    [controls handle:@{@"op":@"exchange",@"session_id":@"a",@"mod":@YES,@"turn_id":@"turn-a"}];
    [controls handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES,@"turn_id":@"turn-b"}];
    [controls tick];
    [controls handle:@{@"op":@"select",@"session_id":@"b"}];
    feedKey(controls,3,YES); feedKey(controls,3,NO);
    CHECK(([[controls handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES,@"turn_id":@"turn-b"}][@"actions"] count]==0));
    usleep(250000); [controls tick];
    feedKey(controls,3,YES); feedKey(controls,3,NO);
    CHECK(([[controls handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES,@"turn_id":@"turn-b"}][@"actions"] count]==1));
    feedKey(controls,2,YES); feedKey(controls,2,NO); // New workflow page isn't displayed yet.
    feedKey(controls,4,YES); feedKey(controls,4,NO);
    CHECK(([[controls handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES}][@"actions"] count]==0));
    usleep(250000); [controls tick];
    feedKey(controls,4,YES); feedKey(controls,4,NO);
    CHECK(([[controls handle:@{@"op":@"exchange",@"session_id":@"b",@"mod":@YES}][@"actions"] count]==1));
    NSDictionary *push=@{@"kind":@"push",@"values":@[@1,@0,@0,@0]};
    [controls input:push];
    [controls syncControlLevels:@{@"kind":@"push",@"values":@[@0,@0,@0,@0]}]; // Release discarded during repaint.
    usleep(250000); [controls tick];
    CHECK([[controls handle:@{@"op":@"status"}][@"selected"] isEqual:@"a"]);
    [controls input:push];
    CHECK([[controls handle:@{@"op":@"status"}][@"selected"] isEqual:@"b"]);
    puts("normal controls: STOP/workflow keys require the displayed session/page; discarded dial releases rearm the next press");
    return 0;
} }
