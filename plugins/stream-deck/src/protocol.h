#import <Foundation/Foundation.h>

typedef struct {
    unsigned short pid;
    const char *name;
    int keys, columns, pixels, rotation, dials, touchWidth;
} SDModel;

const SDModel *SDModelForPID(unsigned short pid);
NSArray<NSData *> *SDImageReports(NSData *jpeg, int key, int touchWidth, BOOL rotated);
NSDictionary *SDDecode(const SDModel *model, NSData *report);
