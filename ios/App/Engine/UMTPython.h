#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^UMTReply)(NSString *_Nullable result, NSString *_Nullable error);

/// Hosts the Python interpreter and the `_umt` module that Engine/umt_engine.py calls.
@interface UMTPython : NSObject

/// Receives progress events as JSON. Called on engine threads.
@property (class, nonatomic, copy, nullable) void (^eventHandler)(NSString *job, NSString *json);
/// Evaluates JavaScript and replies with its console output. Called on engine threads.
@property (class, nonatomic, copy, nullable) void (^scriptEvaluator)(NSString *code, UMTReply reply);

/// Starts Python once and returns the loaded yt-dlp version. Slow, keep it off the main thread.
+ (nullable NSString *)startWithUpdatesDirectory:(NSString *)updates error:(NSError **)error;

/// Runs a job to completion on the calling thread, which needs a stack of a few megabytes.
+ (NSString *)run:(NSString *)payload;

/// Never blocks, safe on the main thread.
+ (void)cancelJob:(NSString *)job;
/// Forgets the cancelled state of a job that has ended.
+ (void)finishJob:(NSString *)job;

@end

NS_ASSUME_NONNULL_END
