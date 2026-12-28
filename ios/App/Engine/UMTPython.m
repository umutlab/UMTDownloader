#include <Python/Python.h>

#import "UMTPython.h"

#import <CommonCrypto/CommonCryptor.h>
#import <ffmpegkit/FFmpegKit.h>
#import <ffmpegkit/FFmpegKitConfig.h>
#import <ffmpegkit/FFprobeKit.h>

static const int64_t kScriptTimeout = 60 * NSEC_PER_SEC;

static void (^gEventHandler)(NSString *, NSString *);
static void (^gScriptEvaluator)(NSString *, UMTReply);
static NSLock *gLock;
static NSMutableSet<NSString *> *gCancelled;
static NSMutableDictionary<NSString *, NSNumber *> *gSessions;

static NSString *StringFromPython(PyObject *object) {
    Py_ssize_t length = 0;
    const char *bytes = PyUnicode_AsUTF8AndSize(object, &length);
    if (bytes == NULL) {
        return nil;
    }
    return [[NSString alloc] initWithBytes:bytes length:(NSUInteger)length encoding:NSUTF8StringEncoding];
}

static PyObject *PythonFromString(NSString *string) {
    NSData *data = [string ?: @"" dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return PyUnicode_DecodeUTF8(data.bytes, (Py_ssize_t)data.length, "replace");
}

#pragma mark - _umt module

static PyObject *umt_event(PyObject *self, PyObject *args) {
    PyObject *job, *json;
    if (!PyArg_ParseTuple(args, "UU", &job, &json)) {
        return NULL;
    }
    @autoreleasepool {
        NSString *jobString = StringFromPython(job);
        NSString *jsonString = StringFromPython(json);
        if (jobString == nil || jsonString == nil) {
            return NULL;
        }
        void (^handler)(NSString *, NSString *) = gEventHandler;
        if (handler) {
            handler(jobString, jsonString);
        }
    }
    Py_RETURN_NONE;
}

static PyObject *umt_cancelled(PyObject *self, PyObject *args) {
    PyObject *job;
    if (!PyArg_ParseTuple(args, "U", &job)) {
        return NULL;
    }
    @autoreleasepool {
        NSString *jobString = StringFromPython(job);
        if (jobString == nil) {
            return NULL;
        }
        [gLock lock];
        BOOL cancelled = [gCancelled containsObject:jobString];
        [gLock unlock];
        return PyBool_FromLong(cancelled);
    }
}

static PyObject *umt_run_tool(PyObject *self, PyObject *args) {
    PyObject *job, *tool, *list;
    if (!PyArg_ParseTuple(args, "UUO!", &job, &tool, &PyList_Type, &list)) {
        return NULL;
    }
    @autoreleasepool {
        NSString *jobString = StringFromPython(job);
        NSString *toolString = StringFromPython(tool);
        if (jobString == nil || toolString == nil) {
            return NULL;
        }
        NSMutableArray<NSString *> *arguments = [NSMutableArray array];
        for (Py_ssize_t i = 0; i < PyList_Size(list); i++) {
            NSString *argument = StringFromPython(PyList_GetItem(list, i));
            if (argument == nil) {
                return NULL;
            }
            [arguments addObject:argument];
        }

        __block long code = 255;
        __block NSString *output = @"";
        Py_BEGIN_ALLOW_THREADS
        if ([toolString isEqualToString:@"ffprobe"]) {
            FFprobeSession *session = [FFprobeSession create:arguments
                                        withCompleteCallback:nil
                                             withLogCallback:nil
                                  withLogRedirectionStrategy:LogRedirectionStrategyNeverPrintLogs];
            [FFmpegKitConfig ffprobeExecute:session];
            code = [[session getReturnCode] getValue];
            output = [session getOutput];
        } else {
            __block CFAbsoluteTime lastBeat = 0;
            // Reports life during long conversions. It also repeats a cancellation that arrived while
            // ffmpeg-kit was starting the session, because starting clears the cancel flag.
            StatisticsCallback onStatistics = ^(Statistics *statistics) {
                [gLock lock];
                BOOL isCancelled = [gCancelled containsObject:jobString];
                [gLock unlock];
                if (isCancelled) {
                    [FFmpegKit cancel:[statistics getSessionId]];
                } else if (CFAbsoluteTimeGetCurrent() - lastBeat > 1) {
                    lastBeat = CFAbsoluteTimeGetCurrent();
                    void (^handler)(NSString *, NSString *) = gEventHandler;
                    if (handler) {
                        handler(jobString, @"{\"alive\": true}");
                    }
                }
            };
            FFmpegSession *session = [FFmpegSession create:arguments
                                      withCompleteCallback:nil
                                           withLogCallback:nil
                                    withStatisticsCallback:onStatistics
                                withLogRedirectionStrategy:LogRedirectionStrategyNeverPrintLogs];
            [gLock lock];
            BOOL cancelled = [gCancelled containsObject:jobString];
            if (!cancelled) {
                gSessions[jobString] = @([session getSessionId]);
            }
            [gLock unlock];
            if (!cancelled) {
                [FFmpegKitConfig ffmpegExecute:session];
                code = [[session getReturnCode] getValue];
                output = [session getOutput];
                [gLock lock];
                [gSessions removeObjectForKey:jobString];
                [gLock unlock];
            }
        }
        Py_END_ALLOW_THREADS

        PyObject *text = PythonFromString(output);
        return text ? Py_BuildValue("(lN)", code, text) : NULL;
    }
}

static PyObject *umt_solve_js(PyObject *self, PyObject *args) {
    PyObject *code;
    if (!PyArg_ParseTuple(args, "U", &code)) {
        return NULL;
    }
    @autoreleasepool {
        NSString *codeString = StringFromPython(code);
        void (^evaluator)(NSString *, UMTReply) = gScriptEvaluator;
        if (codeString == nil) {
            return NULL;
        }
        if (evaluator == nil) {
            PyErr_SetString(PyExc_RuntimeError, "no evaluator");
            return NULL;
        }
        __block NSString *result = nil;
        __block NSString *failure = nil;
        long timedOut = 0;
        Py_BEGIN_ALLOW_THREADS
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        // The reply only touches its own box, so one that arrives after the timeout is harmless.
        NSMutableArray<NSString *> *box = [NSMutableArray array];
        evaluator(codeString, ^(NSString *value, NSString *error) {
            @synchronized (box) {
                [box addObject:value ? @"1" : @"0"];
                [box addObject:value ?: error ?: @"unknown error"];
            }
            dispatch_semaphore_signal(done);
        });
        timedOut = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, kScriptTimeout));
        if (!timedOut) {
            @synchronized (box) {
                if ([box[0] isEqualToString:@"1"]) {
                    result = box[1];
                } else {
                    failure = box[1];
                }
            }
        }
        Py_END_ALLOW_THREADS
        if (result == nil) {
            PyErr_SetString(PyExc_RuntimeError, timedOut ? "timed out" : (failure.UTF8String ?: "failed"));
            return NULL;
        }
        return PythonFromString(result);
    }
}

static PyObject *umt_aes_cbc_decrypt(PyObject *self, PyObject *args) {
    Py_buffer key, iv, data;
    if (!PyArg_ParseTuple(args, "y*y*y*", &key, &iv, &data)) {
        return NULL;
    }
    PyObject *output = NULL;
    BOOL validKey = key.len == kCCKeySizeAES128 || key.len == kCCKeySizeAES192 || key.len == kCCKeySizeAES256;
    if (!validKey || iv.len != kCCBlockSizeAES128 || data.len % kCCBlockSizeAES128 != 0) {
        PyErr_SetString(PyExc_ValueError, "invalid AES-CBC key, IV or data length");
    } else if ((output = PyBytes_FromStringAndSize(NULL, data.len)) != NULL) {
        char *destination = PyBytes_AsString(output);
        CCCryptorStatus status;
        size_t written = 0;
        Py_BEGIN_ALLOW_THREADS
        status = CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, key.buf, (size_t)key.len, iv.buf,
                         data.buf, (size_t)data.len, destination, (size_t)data.len, &written);
        Py_END_ALLOW_THREADS
        if (status != kCCSuccess || written != (size_t)data.len) {
            Py_CLEAR(output);
            PyErr_Format(PyExc_ValueError, "AES-CBC failed (%d)", (int)status);
        }
    }
    PyBuffer_Release(&key);
    PyBuffer_Release(&iv);
    PyBuffer_Release(&data);
    return output;
}

static PyMethodDef umt_methods[] = {
    {"event", umt_event, METH_VARARGS, NULL},
    {"cancelled", umt_cancelled, METH_VARARGS, NULL},
    {"run_tool", umt_run_tool, METH_VARARGS, NULL},
    {"solve_js", umt_solve_js, METH_VARARGS, NULL},
    {"aes_cbc_decrypt", umt_aes_cbc_decrypt, METH_VARARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef umt_module = {
    PyModuleDef_HEAD_INIT, .m_name = "_umt", .m_size = -1, .m_methods = umt_methods,
};

static PyObject *PyInit__umt(void) {
    return PyModule_Create(&umt_module);
}

#pragma mark - Python helpers

/// Clears the current exception and returns its text.
static NSString *TakePythonError(void) {
    PyObject *exception = PyErr_GetRaisedException();
    if (exception == NULL) {
        return @"Unknown Python error";
    }
    PyObject *text = PyObject_Str(exception);
    NSString *message = text ? StringFromPython(text) : nil;
    message = [NSString stringWithFormat:@"%s: %@", Py_TYPE(exception)->tp_name, message ?: @""];
    Py_XDECREF(text);
    Py_DECREF(exception);
    PyErr_Clear();
    return message;
}

static NSString *CallEngine(NSString *function, NSArray<NSString *> *arguments, NSString **failure) {
    NSString *value = nil;
    PyObject *module = PyImport_ImportModule("umt_engine");
    PyObject *callable = module ? PyObject_GetAttrString(module, function.UTF8String) : NULL;
    PyObject *tuple = callable ? PyTuple_New((Py_ssize_t)arguments.count) : NULL;
    for (NSUInteger i = 0; tuple && i < arguments.count; i++) {
        PyObject *item = PythonFromString(arguments[i]);
        if (item == NULL || PyTuple_SetItem(tuple, (Py_ssize_t)i, item) != 0) {
            Py_CLEAR(tuple);
        }
    }
    PyObject *result = tuple ? PyObject_CallObject(callable, tuple) : NULL;
    if (result) {
        value = StringFromPython(result);
    }
    if (value == nil) {
        *failure = TakePythonError();
    }
    Py_XDECREF(result);
    Py_XDECREF(tuple);
    Py_XDECREF(callable);
    Py_XDECREF(module);
    return value;
}

static PyStatus InitializePython(NSString *resources) {
    PyPreConfig preconfig;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        return status;
    }
    PyImport_AppendInittab("_umt", PyInit__umt);

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.buffered_stdio = 0;
    config.write_bytecode = 0;
    config.install_signal_handlers = 1;
    config.use_system_logger = 1;
    status = PyConfig_SetBytesString(&config, &config.home,
                                     [resources stringByAppendingPathComponent:@"python"].fileSystemRepresentation);
    if (!PyStatus_Exception(status)) {
        status = Py_InitializeFromConfig(&config);
    }
    PyConfig_Clear(&config);
    if (!PyStatus_Exception(status)) {
        // Added afterwards because initialization computes sys.path itself.
        PyObject *path = PySys_GetObject("path");
        PyObject *engine = PythonFromString([resources stringByAppendingPathComponent:@"Engine"]);
        if (path == NULL || engine == NULL || PyList_Insert(path, 0, engine) != 0) {
            PyErr_Clear();
            status = PyStatus_Error("sys.path is not available");
        }
        Py_XDECREF(engine);
    }
    return status;
}

@implementation UMTPython

+ (void)initialize {
    if (self == [UMTPython class]) {
        gLock = [NSLock new];
        gCancelled = [NSMutableSet set];
        gSessions = [NSMutableDictionary dictionary];
    }
}

+ (void (^)(NSString *, NSString *))eventHandler {
    return gEventHandler;
}

+ (void)setEventHandler:(void (^)(NSString *, NSString *))eventHandler {
    gEventHandler = [eventHandler copy];
}

+ (void (^)(NSString *, UMTReply))scriptEvaluator {
    return gScriptEvaluator;
}

+ (void)setScriptEvaluator:(void (^)(NSString *, UMTReply))scriptEvaluator {
    gScriptEvaluator = [scriptEvaluator copy];
}

+ (NSString *)startWithUpdatesDirectory:(NSString *)updates error:(NSError **)error {
    NSString *resources = NSBundle.mainBundle.resourcePath;
    NSString *failure = nil;
    NSString *version = nil;

    PyStatus status = InitializePython(resources);
    if (PyStatus_Exception(status)) {
        failure = @(status.err_msg ?: "Python could not start");
    } else {
        version = CallEngine(@"start", @[[resources stringByAppendingPathComponent:@"packages"], updates], &failure);
        PyEval_SaveThread();
    }
    if (version == nil && error) {
        *error = [NSError errorWithDomain:@"UMTPython" code:1
                                 userInfo:@{NSLocalizedDescriptionKey: failure ?: @"Python could not start"}];
    }
    return version;
}

+ (NSString *)run:(NSString *)payload {
    PyGILState_STATE state = PyGILState_Ensure();
    NSString *failure = nil;
    NSString *response = CallEngine(@"run", @[payload], &failure);
    PyGILState_Release(state);
    if (response == nil) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"error": failure ?: @"Unknown error"}
                                                       options:0 error:nil];
        response = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    }
    return response;
}

+ (void)cancelJob:(NSString *)job {
    [gLock lock];
    [gCancelled addObject:job];
    NSNumber *session = gSessions[job];
    [gLock unlock];
    if (session) {
        [FFmpegKit cancel:session.longValue];
    }
}

+ (void)finishJob:(NSString *)job {
    [gLock lock];
    [gCancelled removeObject:job];
    [gLock unlock];
}

@end
