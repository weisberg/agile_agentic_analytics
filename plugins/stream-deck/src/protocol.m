// Packet layouts derived from the MIT-licensed, pinned python-elgato-streamdeck
// sources in vendor/protocol. See references/RESEARCH.md for provenance.
#import "protocol.h"

static const SDModel models[] = {
    {0x006d,"Original V2",15,5,72,180,0,0},
    {0x0080,"MK.2",15,5,72,180,0,0},
    {0x00a5,"MK.2 Scissor",15,5,72,180,0,0},
    {0x00b9,"MK.2 Module/V2",15,5,72,180,0,0},
    {0x006c,"XL",32,8,96,180,0,0},
    {0x008f,"XL V2",32,8,96,180,0,0},
    {0x00ba,"XL V2 Module",32,8,96,180,0,0},
    {0x0084,"+",8,4,120,0,4,800},
    {0x00c6,"+ XL",36,9,112,90,6,1200},
};
const SDModel *SDModelForPID(unsigned short pid) {
    for (size_t i=0;i<sizeof(models)/sizeof(*models);i++) if (models[i].pid==pid) return &models[i];
    return NULL;
}
static void u16(unsigned char *p, int v) { p[0]=v&255; p[1]=(v>>8)&255; }
NSArray<NSData *> *SDImageReports(NSData *jpeg, int key, int touchWidth, BOOL rotated) {
    if (!jpeg.length || jpeg.length>1024*1024 || key<0 || key>35) return @[];
    NSMutableArray *reports=[NSMutableArray array];
    NSUInteger header=touchWidth?16:8, chunk=1024-header;
    for (NSUInteger offset=0,page=0;offset<jpeg.length;offset+=chunk,page++) {
        NSMutableData *report=[NSMutableData dataWithLength:1024];
        unsigned char *p=report.mutableBytes;
        NSUInteger n=MIN(chunk,jpeg.length-offset);
        p[0]=2; p[1]=touchWidth?0x0c:7;
        if (touchWidth) {
            u16(p+6,rotated?100:touchWidth); u16(p+8,rotated?touchWidth:100);
            p[10]=(offset+n==jpeg.length); u16(p+11,(int)page); u16(p+13,(int)n);
        } else {
            p[2]=key; p[3]=(offset+n==jpeg.length); u16(p+4,(int)n); u16(p+6,(int)page);
        }
        memcpy(p+header,(const char *)jpeg.bytes+offset,n);
        [reports addObject:report];
    }
    return reports;
}
NSDictionary *SDDecode(const SDModel *m, NSData *report) {
    const unsigned char *p=report.bytes; NSUInteger n=report.length;
    if (!m || n<4 || p[0]!=1) return nil;
    if ((!m->dials || p[1]==0) && n>=4+(NSUInteger)m->keys) {
        NSMutableArray *keys=[NSMutableArray array];
        for (int i=0;i<m->keys;i++) [keys addObject:@(p[4+i]!=0)];
        return @{ @"kind":@"keys", @"values":keys };
    }
    if (m->dials && p[1]==3 && n>=5+(NSUInteger)m->dials && p[4]<=1) {
        NSMutableArray *values=[NSMutableArray array];
        for (int i=0;i<m->dials;i++) [values addObject:@(p[4]==1?(int)(int8_t)p[5+i]:(p[5+i]!=0))];
        return @{ @"kind":p[4]==1?@"turn":@"push", @"values":values };
    }
    if (m->dials && p[1]==2 && n>=10 && p[4]>=1 && p[4]<=3) {
        return @{ @"kind":@"touch", @"gesture":@(p[4]), @"x":@(p[6]+(p[7]<<8)), @"y":@(p[8]+(p[9]<<8)) };
    }
    return nil;
}
