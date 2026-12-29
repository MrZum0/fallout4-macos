#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface F4TaskRunner : NSObject

@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, readonly) BOOL hasInteractiveInput;
@property (nonatomic, copy, nullable) void (^onOutputChunk)(NSString *chunk);
@property (nonatomic, copy, nullable) void (^onExit)(int exitCode, BOOL cancelled);

- (BOOL)launchExecutable:(NSString *)exePath
               arguments:(NSArray<NSString *> *)arguments
        workingDirectory:(nullable NSString *)cwd
        extraEnvironment:(nullable NSDictionary<NSString *, NSString *> *)extraEnv
                  usePTY:(BOOL)usePTY
                   error:(NSError **)error;

- (void)sendInputLine:(NSString *)line;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
