// Exercise the actual private production layout predicate, not a copy of it.
#define main stream_deck_program_main
#import "../src/bridge.m"
#undef main
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x); return 1; } } while(0)
int main(void) { @autoreleasepool {
    const SDModel *small=SDModelForPID(0x80), *plus=SDModelForPID(0x84), *xl=SDModelForPID(0xc6);
    CHECK(permissionFits(small,@"{\"command\":\"git status\"}"));
    NSString *wide=[@"" stringByPaddingToLength:240 withString:@"Ｗ" startingAtIndex:0];
    CHECK(!permissionFits(small,wide));
    CHECK(!permissionFits(plus,wide));
    CHECK(!permissionFits(xl,wide));
    CHECK(permissionFits(xl,@"{\"command\":\"git diff --stat\"}"));
    puts("permission layout: complete input must fit keys or the strip; clipped wide-character summaries defer");
    return 0;
} }
