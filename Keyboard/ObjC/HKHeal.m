#import "HKHeal.h"
#import <objc/runtime.h>
#import <dlfcn.h>

typedef struct {
    Class cls;
    SEL sel;
    BOOL meta;
    uintptr_t imp;
} HKFound;

static NSString *HKImageName(const char *path) {
    return path ? [@(path) lastPathComponent] : @"?";
}

/// For each address, the method whose code starts closest below it, among the classes of `imagePath`.
/// One pass over the image's classes serves every address, since a big framework has thousands.
static void HKNearestMethods(const uintptr_t *addresses, HKFound *found, NSUInteger count, const char *imagePath) {
    for (NSUInteger i = 0; i < count; i++) found[i] = (HKFound){ Nil, NULL, NO, 0 };
    unsigned int classCount = 0;
    const char **names = objc_copyClassNamesForImage(imagePath, &classCount);
    if (!names) return;
    for (unsigned int c = 0; c < classCount; c++) {
        Class cls = objc_getClass(names[c]);
        if (!cls) continue;
        for (int pass = 0; pass < 2; pass++) {
            Class target = pass == 0 ? cls : object_getClass(cls);
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(target, &methodCount);
            for (unsigned int m = 0; m < methodCount; m++) {
                uintptr_t imp = (uintptr_t)method_getImplementation(methods[m]);
                for (NSUInteger i = 0; i < count; i++) {
                    if (imp <= addresses[i] && imp > found[i].imp) {
                        found[i] = (HKFound){ cls, method_getName(methods[m]), pass == 1, imp };
                    }
                }
            }
            free(methods);
        }
    }
    free(names);
}

static HKFound HKNearestMethod(uintptr_t address, const char *imagePath) {
    HKFound found;
    HKNearestMethods(&address, &found, 1, imagePath);
    return found;
}

static BOOL HKShouldName(NSString *image) {
    return [image isEqualToString:@"UIKitCore"] || [image isEqualToString:@"WebKit"] || [image isEqualToString:@"WebCore"]
        || [image isEqualToString:@"AVFAudio"] || [image isEqualToString:@"Speech"] || [image isEqualToString:@"Foundation"];
}

NSArray<NSString *> *HKNameFrames(NSArray<NSNumber *> *addresses) {
    NSUInteger count = MIN(addresses.count, (NSUInteger)24);
    uintptr_t raw[24];
    Dl_info infos[24];
    BOOL known[24];
    HKFound found[24];
    for (NSUInteger i = 0; i < count; i++) {
        raw[i] = (uintptr_t)addresses[i].unsignedLongLongValue;
        known[i] = dladdr((const void *)raw[i], &infos[i]) && infos[i].dli_fname;
        found[i] = (HKFound){ Nil, NULL, NO, 0 };
    }
    // One class scan per framework worth naming.
    NSMutableSet<NSString *> *scanned = [NSMutableSet set];
    for (NSUInteger i = 0; i < count; i++) {
        if (!known[i]) continue;
        NSString *path = @(infos[i].dli_fname);
        if (!HKShouldName(path.lastPathComponent) || [scanned containsObject:path]) continue;
        [scanned addObject:path];
        uintptr_t batch[24];
        NSUInteger slots[24];
        NSUInteger n = 0;
        for (NSUInteger j = i; j < count; j++) {
            if (known[j] && strcmp(infos[j].dli_fname, infos[i].dli_fname) == 0) { batch[n] = raw[j]; slots[n] = j; n++; }
        }
        HKFound results[24];
        HKNearestMethods(batch, results, n, infos[i].dli_fname);
        for (NSUInteger k = 0; k < n; k++) found[slots[k]] = results[k];
    }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        if (!known[i]) { [lines addObject:[NSString stringWithFormat:@"%lu  ?", (unsigned long)i]]; continue; }
        NSString *image = HKImageName(infos[i].dli_fname);
        uintptr_t symbolStart = (uintptr_t)infos[i].dli_saddr;
        NSString *symbol = infos[i].dli_sname ? @(infos[i].dli_sname) : nil;
        // An exported C function that starts after the nearest method is the better name.
        if (found[i].cls && !(symbol && symbolStart > found[i].imp)) {
            symbol = [NSString stringWithFormat:@"%c[%s %s] + %lu", found[i].meta ? '+' : '-',
                      class_getName(found[i].cls), sel_getName(found[i].sel), (unsigned long)(raw[i] - found[i].imp)];
        } else if (symbol) {
            symbol = [NSString stringWithFormat:@"%@ + %lu", symbol, (unsigned long)(raw[i] - symbolStart)];
        }
        [lines addObject:[NSString stringWithFormat:@"%lu  %@  %@", (unsigned long)i, image, symbol ?: @"?"]];
    }
    return lines;
}

NSString * _Nullable HKBlockedCaller(NSArray<NSNumber *> *addresses) {
    BOOL afterCheck = NO;
    for (NSNumber *number in addresses) {
        uintptr_t address = (uintptr_t)number.unsignedLongLongValue;
        Dl_info info;
        if (!dladdr((const void *)address, &info) || !info.dli_fname) continue;
        NSString *image = HKImageName(info.dli_fname);
        NSString *symbol = info.dli_sname ? @(info.dli_sname) : @"";
        if (!afterCheck) {
            if ([symbol containsString:@"AssertForExtensionType"]) afterCheck = YES;
            continue;
        }
        // The first UIKit frame above the check is the public call that iOS refuses in keyboards.
        if (![image isEqualToString:@"UIKitCore"]) return nil;
        HKFound found = HKNearestMethod(address, info.dli_fname);
        if (!found.cls) return nil;
        // Too far into a method to be sure it's this one, not a C function that sits after it.
        if (address - found.imp > 4096) return nil;
        // Only a method that returns nothing can be switched off safely (see HKPatchMethods).
        Method method = found.meta ? class_getClassMethod(found.cls, found.sel) : class_getInstanceMethod(found.cls, found.sel);
        if (!method) return nil;
        char returnType[64] = {0};
        method_getReturnType(method, returnType, sizeof returnType);
        char *type = returnType;
        while (*type && strchr("rnNoORV", *type)) type++;
        if (*type != 'v') return nil;
        return [NSString stringWithFormat:@"%s|%s|%d", class_getName(found.cls), sel_getName(found.sel), found.meta ? 1 : 0];
    }
    return nil;
}

NSArray<NSString *> *HKPatchMethods(NSArray<NSString *> *methods) {
    NSMutableArray<NSString *> *patched = [NSMutableArray array];
    for (NSString *entry in methods) {
        NSArray<NSString *> *parts = [entry componentsSeparatedByString:@"|"];
        if (parts.count != 3) continue;
        Class cls = objc_getClass(parts[0].UTF8String);
        if (!cls) continue;
        BOOL meta = [parts[2] isEqualToString:@"1"];
        Class target = meta ? object_getClass(cls) : cls;
        SEL sel = sel_registerName(parts[1].UTF8String);
        Method method = class_getInstanceMethod(target, sel);
        if (!method) continue;
        char returnType[64] = {0};
        method_getReturnType(method, returnType, sizeof returnType);
        // Skip qualifiers like 'r' (const) and 'V' (oneway).
        char *type = returnType;
        while (*type && strchr("rnNoORV", *type)) type++;
        // Only methods that return nothing are safe to switch off. Returning nil or 0 from anything else
        // (build 19 nil'ed UIAlertController's init) just moves the crash to whoever uses the result.
        if (*type != 'v') continue;
        if ([parts[0] hasPrefix:@"UIAlertController"] || [parts[1] hasPrefix:@"init"]) continue;
        IMP stub = imp_implementationWithBlock(^(__unused id me) {});
        // Add it on this class first, so a subclass doesn't change its superclass's method.
        if (!class_addMethod(target, sel, stub, method_getTypeEncoding(method))) {
            method_setImplementation(method, stub);
        }
        [patched addObject:[NSString stringWithFormat:@"%c[%@ %@]", meta ? '+' : '-', parts[0], parts[1]]];
    }
    return patched;
}
