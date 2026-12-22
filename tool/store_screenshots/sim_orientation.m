// Rotates a booted iOS simulator without the Simulator app's window (works
// on a locked Mac): sends the device orientation event the app's Rotate menu
// sends, to the simulator's workspace port.
//   clang -fobjc-arc -framework Foundation -o sim_orientation sim_orientation.m
//   sim_orientation <udid> portrait|landscape
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach/mach.h>

@interface NSObject (CoreSimulatorPrivate)
+ (id)sharedServiceContextForDeveloperDir:(NSString *)dir error:(NSError **)error;
- (id)defaultDeviceSetWithError:(NSError **)error;
- (NSArray *)devices;
- (NSUUID *)UDID;
- (mach_port_t)lookup:(NSString *)name error:(NSError **)error;
@end

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc != 3) { fprintf(stderr, "usage: sim_orientation <udid> portrait|landscape\n"); return 2; }
    if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW)) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    NSPipe *pipe = [NSPipe pipe];
    NSTask *task = [NSTask new];
    task.launchPath = @"/usr/bin/xcode-select"; task.arguments = @[@"-p"]; task.standardOutput = pipe;
    [task launch]; [task waitUntilExit];
    NSString *dir = [[[NSString alloc] initWithData:[pipe.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSError *error = nil;
    id set = [[NSClassFromString(@"SimServiceContext") sharedServiceContextForDeveloperDir:dir error:&error] defaultDeviceSetWithError:&error];
    for (id device in [set devices]) {
      if (![[[device UDID] UUIDString] isEqualToString:@(argv[1])]) continue;
      mach_port_t port = [device lookup:@"PurpleWorkspacePort" error:&error];
      if (port == MACH_PORT_NULL) { fprintf(stderr, "no workspace port: %s\n", error.description.UTF8String); return 1; }
      // GSEvent: type 50 (device orientation changed) with the host flag,
      // record size 4, UIDeviceOrientation (3: Rotate Left from portrait)
      uint8_t message[112] = {0};
      mach_msg_header_t *header = (mach_msg_header_t *)message;
      header->msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
      header->msgh_size = sizeof(message);
      header->msgh_remote_port = port;
      header->msgh_id = 0x7B;
      *(uint32_t *)(message + 0x18) = 50 | 0x20000;
      *(uint32_t *)(message + 0x48) = 4;
      *(uint32_t *)(message + 0x4C) = strcmp(argv[2], "landscape") == 0 ? 3 : 1;
      kern_return_t sent = mach_msg(header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(message), 0, MACH_PORT_NULL, 2000, MACH_PORT_NULL);
      if (sent != KERN_SUCCESS) { fprintf(stderr, "send failed: %s\n", mach_error_string(sent)); return 1; }
      return 0;
    }
    fprintf(stderr, "no simulator %s %s\n", argv[1], error.description.UTF8String ?: "");
    return 1;
  }
}
