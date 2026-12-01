#import "../src/protocol.h"
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); return 1; } } while(0)
int main(void) { @autoreleasepool {
    CHECK(SDModelForPID(0xc6)->keys==36);
    CHECK(SDModelForPID(0xc6)->rotation==90);
    CHECK(SDModelForPID(0x84)->dials==4);
    CHECK(SDModelForPID(0x60)==NULL); // Original's BMP protocol is deliberately unsupported.
    NSMutableData *jpeg=[NSMutableData dataWithLength:2033];
    memset(jpeg.mutableBytes,0xab,jpeg.length);
    NSArray *packets=SDImageReports(jpeg,35,0,NO);
    CHECK(packets.count==3);
    const unsigned char *a=[packets[0] bytes], *b=[packets[2] bytes];
    CHECK([packets[0] length]==1024 && a[0]==2 && a[1]==7 && a[2]==35 && a[3]==0);
    CHECK(a[4]==0xf8 && a[5]==3 && a[6]==0 && a[8]==0xab);
    CHECK(b[3]==1 && b[4]==1 && b[5]==0 && b[6]==2 && b[8]==0xab && b[9]==0);
    CHECK(SDImageReports(jpeg,-1,0,NO).count==0);
    NSArray *touch=SDImageReports(jpeg,0,1200,YES);
    a=[touch[0] bytes]; b=[touch[2] bytes];
    CHECK(a[1]==0xc && a[6]==100 && a[7]==0 && a[8]==0xb0 && a[9]==4);
    CHECK(a[13]==0xf0 && a[14]==3 && b[10]==1 && b[11]==2);
    touch=SDImageReports(jpeg,0,800,NO); a=[touch[0] bytes];
    CHECK(a[6]==0x20 && a[7]==3 && a[8]==100);
    unsigned char keys[40]={1,0,36,0}; keys[4]=1; keys[39]=1;
    NSDictionary *e=SDDecode(SDModelForPID(0xc6),[NSData dataWithBytes:keys length:40]);
    CHECK([e[@"kind"] isEqual:@"keys"] && [e[@"values"] count]==36);
    CHECK([e[@"values"][35] boolValue] && ![e[@"values"][1] boolValue]);
    CHECK(SDDecode(SDModelForPID(0xc6),[NSData dataWithBytes:keys length:39])==nil);
    unsigned char dial[14]={1,3,0,0,1,255,2,128,127,0,0};
    e=SDDecode(SDModelForPID(0xc6),[NSData dataWithBytes:dial length:14]);
    CHECK([e[@"kind"] isEqual:@"turn"] && [e[@"values"][0] intValue]==-1 && [e[@"values"][2] intValue]==-128);
    dial[4]=0; dial[5]=1;
    e=SDDecode(SDModelForPID(0x84),[NSData dataWithBytes:dial length:14]);
    CHECK([e[@"kind"] isEqual:@"push"] && [e[@"values"][0] boolValue]);
    unsigned char tap[14]={1,2,0,0,1,0,0x20,3,50,0};
    e=SDDecode(SDModelForPID(0x84),[NSData dataWithBytes:tap length:14]);
    CHECK([e[@"kind"] isEqual:@"touch"] && [e[@"x"] intValue]==800 && [e[@"y"] intValue]==50);
    puts("protocol: model allowlist, key/LCD fragmentation, rotation dimensions, input bounds, signed dials, and touch passed");
    return 0;
} }
