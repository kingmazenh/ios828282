#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#pragma mark - Storage

static NSString * const kGGUsername = @"gg_username";
static NSString * const kGGTargetUsername = @"gg_target_username";
static NSString * const kGGName = @"gg_name";
static NSString * const kGGBio = @"gg_bio";
static NSString * const kGGAvatarPath = @"gg_avatar_path";
static NSString * const kGGEnabled = @"gg_enabled";

static NSUserDefaults *GGDefaults(void) { return NSUserDefaults.standardUserDefaults; }

static NSURL *GGProfilesRoot(void) {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *root = [base URLByAppendingPathComponent:@"GGSpoof/Profiles" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:nil];
    return root;
}

static NSString *GGSafeProfileKey(NSString *username) {
    NSString *lower = username.lowercaseString ?: @"profile";
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_-"];
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if ([allowed characterIsMember:c]) [out appendFormat:@"%C", c];
    }
    return out.length ? out : @"profile";
}

#pragma mark - Helpers

static UIViewController *GGTopController(void) {
    UIWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) { window = candidate; break; }
            }
            if (window) break;
        }
    }
    if (!window) window = UIApplication.sharedApplication.keyWindow;
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:UINavigationController.class]) vc = ((UINavigationController *)vc).visibleViewController;
    if ([vc isKindOfClass:UITabBarController.class]) vc = ((UITabBarController *)vc).selectedViewController;
    return vc;
}

static NSString *GGDecodeHTML(NSString *input) {
    if (!input.length) return input;
    NSString *wrapped = [NSString stringWithFormat:@"<html><head><meta charset=\"utf-8\"></head><body>%@</body></html>", input];
    NSData *data = [wrapped dataUsingEncoding:NSUTF8StringEncoding];
    NSAttributedString *decoded = [[NSAttributedString alloc] initWithData:data
        options:@{ NSDocumentTypeDocumentAttribute: NSHTMLTextDocumentType,
                   NSCharacterEncodingDocumentAttribute: @(NSUTF8StringEncoding) }
        documentAttributes:nil error:nil];
    return decoded.string ?: input;
}

static NSString *GGAttribute(NSString *tag, NSString *attribute, NSString *value, NSString *html) {
    if (!html.length || !tag.length || !attribute.length || !value.length) return nil;
    NSString *pattern = [NSString stringWithFormat:@"<%@\\b[^>]*\\b%@\\s*=\\s*(['\"])(.*?)\\1[^>]*>", tag, attribute];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
    if (!match || match.numberOfRanges < 3) return nil;
    NSString *attributeValue = [html substringWithRange:[match rangeAtIndex:2]];
    // Match the requested property/name without assuming HTML attribute order.
    NSString *whole = [html substringWithRange:match.range];
    if (value.length && [whole rangeOfString:value options:NSCaseInsensitiveSearch].location == NSNotFound) return nil;
    return GGDecodeHTML(attributeValue);
}

static NSString *GGMeta(NSString *html, NSString *key, BOOL useName) {
    if (!html.length || !key.length) return nil;
    NSString *pattern = @"<meta\\b[^>]*>";
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:nil];
    NSArray<NSTextCheckingResult *> *matches = [regex matchesInString:html options:0 range:NSMakeRange(0, html.length)];
    for (NSTextCheckingResult *m in matches) {
        NSString *tag = [html substringWithRange:m.range];
        NSString *needle = [NSString stringWithFormat:@"%@\\s*=\\s*(['\"])%@\\1", useName ? @"name" : @"property", key];
        NSRegularExpression *nr = [NSRegularExpression regularExpressionWithPattern:needle options:NSRegularExpressionCaseInsensitive error:nil];
        if (![nr firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)]) continue;
        NSRegularExpression *cr = [NSRegularExpression regularExpressionWithPattern:@"\\bcontent\\s*=\\s*(['\"])(.*?)\\1" options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:nil];
        NSTextCheckingResult *cm = [cr firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
        if (cm.numberOfRanges > 2) return GGDecodeHTML([tag substringWithRange:[cm rangeAtIndex:2]]);
    }
    return nil;
}

static NSString *GGTextInsideClass(NSString *html, NSString *className) {
    if (!html.length || !className.length) return nil;
    NSString *pattern = [NSString stringWithFormat:@"<[^>]+class\\s*=\\s*(['\"])[^'\"]*%@[^'\"]*\\1[^>]*>(.*?)</[^>]+>", className];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:nil];
    NSTextCheckingResult *m = [regex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
    if (!m || m.numberOfRanges < 3) return nil;
    NSString *raw = [html substringWithRange:[m rangeAtIndex:2]];
    NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:@"<[^>]*>" options:0 error:nil];
    raw = [tags stringByReplacingMatchesInString:raw options:0 range:NSMakeRange(0, raw.length) withTemplate:@" "];
    return [GGDecodeHTML(raw) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

#pragma mark - Profile fetcher and menu

@interface GGMenu : NSObject
+ (void)installOnWindow:(UIWindow *)window;
@end

@implementation GGMenu

+ (void)installOnWindow:(UIWindow *)window {
    if (!window || [objc_getAssociatedObject(window, @selector(installOnWindow:)) boolValue]) return;
    objc_setAssociatedObject(window, @selector(installOnWindow:), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleGesture:)];
    gesture.numberOfTouchesRequired = 3;
    gesture.minimumPressDuration = 0.65;
    gesture.cancelsTouchesInView = NO;
    [window addGestureRecognizer:gesture];
}

+ (void)handleGesture:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) [self showMenu];
}

+ (void)showAlert:(UIAlertController *)alert {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = GGTopController();
        if (top && !top.isBeingPresented) [top presentViewController:alert animated:YES completion:nil];
    });
}

+ (void)showMenu {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Telegram Spoof" message:@"اربط حساباً بديلاً بشخص محدد. أدخل اليوزرين بدون @" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"يوزر الشخص المستهدف";
        field.text = [GGDefaults() stringForKey:kGGTargetUsername];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"يوزر الحساب البديل";
        field.text = [GGDefaults() stringForKey:kGGUsername];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"جلب ومعاينة" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *(^normalize)(NSString *) = ^NSString *(NSString *value) {
            NSString *v = [[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] stringByReplacingOccurrencesOfString:@"@" withString:@""];
            return v.lowercaseString;
        };
        NSString *target = normalize(weakAlert.textFields[0].text);
        NSString *username = normalize(weakAlert.textFields[1].text);
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_"];
        BOOL targetOK = target.length && [target rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
        BOOL sourceOK = username.length && [username rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
        if (!targetOK || !sourceOK) {
            [self showMessage:@"Username غير صالح" message:@"أدخل يوزر الشخص المستهدف ويوزر الحساب البديل باستخدام الحروف الإنجليزية والأرقام والشرطة السفلية فقط."];
            return;
        }
        [GGDefaults() setObject:target forKey:kGGTargetUsername];
        [GGDefaults() setObject:username forKey:kGGUsername];
        [self fetchUsername:username];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"الملفات المحفوظة" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self showSavedProfiles];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"استعادة العرض الأصلي" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        [GGDefaults() setBool:NO forKey:kGGEnabled];
        NSMutableDictionary *targetMap = [[GGDefaults() dictionaryForKey:@"gg_target_map"] mutableCopy] ?: [NSMutableDictionary dictionary];
        NSString *target = [GGDefaults() stringForKey:kGGTargetUsername];
        if (target.length) [targetMap removeObjectForKey:target];
        [GGDefaults() setObject:targetMap forKey:@"gg_target_map"];
        [GGDefaults() removeObjectForKey:kGGName];
        [GGDefaults() removeObjectForKey:kGGBio];
        [GGDefaults() removeObjectForKey:kGGAvatarPath];
        [GGDefaults() removeObjectForKey:@"gg_active_profile"];
        [self showMessage:@"تم إيقاف العرض المحلي" message:@"تم إلغاء الربط النشط. الملفات المحفوظة لم تُحذف ويمكن تفعيلها لاحقاً."];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self showAlert:alert];
}

+ (void)showMessage:(NSString *)title message:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"تمام" style:UIAlertActionStyleDefault handler:nil]];
    [self showAlert:a];
}

+ (void)fetchUsername:(NSString *)username {
    [GGDefaults() removeObjectForKey:kGGName];
    [GGDefaults() removeObjectForKey:kGGBio];
    [GGDefaults() removeObjectForKey:kGGAvatarPath];
    NSString *encoded = [username stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://t.me/%@", encoded ?: username]];
    if (!url) { [self showMessage:@"تعذر الجلب" message:@"رابط الحساب غير صالح."]; return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20.0];
    request.HTTPMethod = @"GET";
    [request setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data || ![(NSHTTPURLResponse *)response statusCode] || [(NSHTTPURLResponse *)response statusCode] >= 400) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"فشل الجلب" message:error.localizedDescription ?: @"الحساب غير متاح أو أن Telegram رفض الطلب."]; });
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSString *name = GGMeta(html, @"og:title", NO);
        NSString *bio = GGMeta(html, @"og:description", NO);
        NSString *avatar = GGMeta(html, @"og:image", NO);
        if (!name.length) name = GGTextInsideClass(html, @"tgme_page_title");
        if (!bio.length) bio = GGTextInsideClass(html, @"tgme_page_description");
        if (!avatar.length) {
            NSRegularExpression *r = [NSRegularExpression regularExpressionWithPattern:@"<img\\b[^>]*class\\s*=\\s*(['\"])[^'\"]*tgme_page_photo_image[^'\"]*\\1[^>]*src\\s*=\\s*(['\"])(.*?)\\2" options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:nil];
            NSTextCheckingResult *m = [r firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
            if (m.numberOfRanges > 3) avatar = [html substringWithRange:[m rangeAtIndex:3]];
        }
        name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        bio = [bio stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!name.length && !bio.length && !avatar.length) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"لم يتم العثور على بيانات" message:@"تأكد أن الحساب عام وأن Username صحيح."]; });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (name.length) [GGDefaults() setObject:name forKey:kGGName]; else [GGDefaults() removeObjectForKey:kGGName];
            if (bio.length) [GGDefaults() setObject:bio forKey:kGGBio]; else [GGDefaults() removeObjectForKey:kGGBio];
            if (avatar.length && ([avatar hasPrefix:@"https://"] || [avatar hasPrefix:@"http://"])) {
                [self downloadAvatar:avatar completion:^(NSString *path) {
                    if (path.length) [GGDefaults() setObject:path forKey:kGGAvatarPath];
                    else [GGDefaults() removeObjectForKey:kGGAvatarPath];
                    [self showPreview];
                }];
            } else {
                [GGDefaults() removeObjectForKey:kGGAvatarPath];
                [self showPreview];
            }
        });
    }] resume];
}

+ (void)downloadAvatar:(NSString *)urlString completion:(void (^)(NSString *path))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { if (completion) completion(nil); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:25.0];
    [request setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = (!error && data.length) ? [UIImage imageWithData:data] : nil;
        NSData *jpeg = image ? UIImageJPEGRepresentation(image, 0.94) : nil;
        NSString *savedPath = nil;
        if (jpeg.length) {
            NSURL *dir = [GGProfilesRoot() URLByAppendingPathComponent:@"_incoming" isDirectory:YES];
            [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSURL *file = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.jpg", NSUUID.UUID.UUIDString]];
            if ([jpeg writeToURL:file options:NSDataWritingAtomic error:nil]) savedPath = file.path;
        }
        if (completion) completion(savedPath);
    }] resume];
}

+ (void)saveCurrentProfile {
    NSString *username = [GGDefaults() stringForKey:kGGUsername];
    if (!username.length) { [self showMessage:@"تعذر الحفظ" message:@"لا يوجد Username مرتبط بالبيانات."]; return; }
    NSString *targetUsername = [GGDefaults() stringForKey:kGGTargetUsername];
    if (!targetUsername.length) { [self showMessage:@"تعذر الحفظ" message:@"حدد Username الشخص المستهدف أولاً."]; return; }
    NSString *key = [NSString stringWithFormat:@"%@__%@", GGSafeProfileKey(targetUsername), GGSafeProfileKey(username)];
    NSURL *folder = [GGProfilesRoot() URLByAppendingPathComponent:key isDirectory:YES];
    NSError *error = nil;
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error];
    if (error) { [self showMessage:@"فشل الحفظ" message:error.localizedDescription]; return; }

    NSString *avatarPath = [GGDefaults() stringForKey:kGGAvatarPath];
    NSString *savedAvatarPath = nil;
    if (avatarPath.length && [NSFileManager.defaultManager fileExistsAtPath:avatarPath]) {
        NSURL *dest = [folder URLByAppendingPathComponent:@"avatar.jpg"];
        [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
        if ([NSFileManager.defaultManager copyItemAtPath:avatarPath toPath:dest.path error:nil]) savedAvatarPath = dest.path;
    }

    NSMutableDictionary *record = [NSMutableDictionary dictionary];
    record[@"username"] = username;
    record[@"targetUsername"] = targetUsername;
    record[@"name"] = [GGDefaults() stringForKey:kGGName] ?: @"";
    record[@"bio"] = [GGDefaults() stringForKey:kGGBio] ?: @"";
    record[@"avatar"] = savedAvatarPath ? @"avatar.jpg" : @"";
    record[@"savedAt"] = @([[NSDate date] timeIntervalSince1970]);
    NSData *json = [NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingPrettyPrinted error:&error];
    NSURL *meta = [folder URLByAppendingPathComponent:@"profile.json"];
    if (!json || ![json writeToURL:meta options:NSDataWritingAtomic error:&error]) {
        [self showMessage:@"فشل الحفظ" message:error.localizedDescription ?: @"تعذر كتابة ملف البيانات."];
        return;
    }
    [GGDefaults() setObject:key forKey:@"gg_active_profile"];
    NSMutableDictionary *targetMap = [[GGDefaults() dictionaryForKey:@"gg_target_map"] mutableCopy] ?: [NSMutableDictionary dictionary];
    targetMap[targetUsername] = key;
    [GGDefaults() setObject:targetMap forKey:@"gg_target_map"];
    [GGDefaults() setBool:YES forKey:kGGEnabled];
    [self showMessage:@"تم الحفظ والتفعيل محلياً" message:[NSString stringWithFormat:@"تم حفظ الربط @%@ ← @%@ محلياً ويمكن استعادته بعد إعادة تشغيل التطبيق. لا يزال عرض التغيير داخل Telegram يحتاج Hook متوافقاً.", targetUsername, username]];
}

+ (NSArray<NSDictionary *> *)savedProfileRecords {
    NSMutableArray *items = [NSMutableArray array];
    NSArray<NSURL *> *folders = [NSFileManager.defaultManager contentsOfDirectoryAtURL:GGProfilesRoot() includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    for (NSURL *folder in folders) {
        NSURL *meta = [folder URLByAppendingPathComponent:@"profile.json"];
        NSData *data = [NSData dataWithContentsOfURL:meta];
        if (!data) continue;
        NSDictionary *record = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
        if (![record isKindOfClass:NSDictionary.class] || ![record[@"username"] isKindOfClass:NSString.class]) continue;
        NSMutableDictionary *item = [record mutableCopy];
        item[@"key"] = folder.lastPathComponent;
        item[@"folder"] = folder.path;
        [items addObject:item];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"savedAt"] compare:a[@"savedAt"]];
    }];
    return items;
}

+ (void)activateSavedProfile:(NSDictionary *)record {
    NSString *username = record[@"username"];
    NSString *targetUsername = record[@"targetUsername"];
    NSString *folder = record[@"folder"];
    if (![username isKindOfClass:NSString.class] || ![targetUsername isKindOfClass:NSString.class] || ![folder isKindOfClass:NSString.class]) return;
    [GGDefaults() setObject:username forKey:kGGUsername];
    [GGDefaults() setObject:targetUsername forKey:kGGTargetUsername];
    [GGDefaults() setObject:record[@"name"] ?: @"" forKey:kGGName];
    [GGDefaults() setObject:record[@"bio"] ?: @"" forKey:kGGBio];
    NSString *avatarName = record[@"avatar"];
    NSString *avatarPath = avatarName.length ? [folder stringByAppendingPathComponent:avatarName] : nil;
    if (avatarPath.length && [NSFileManager.defaultManager fileExistsAtPath:avatarPath]) [GGDefaults() setObject:avatarPath forKey:kGGAvatarPath];
    else [GGDefaults() removeObjectForKey:kGGAvatarPath];
    [GGDefaults() setObject:record[@"key"] forKey:@"gg_active_profile"];
    NSMutableDictionary *targetMap = [[GGDefaults() dictionaryForKey:@"gg_target_map"] mutableCopy] ?: [NSMutableDictionary dictionary];
    targetMap[targetUsername] = record[@"key"];
    [GGDefaults() setObject:targetMap forKey:@"gg_target_map"];
    [GGDefaults() setBool:YES forKey:kGGEnabled];
    [self showMessage:@"تم تحميل الربط" message:[NSString stringWithFormat:@"تم تحميل الربط @%@ ← @%@ محلياً. يلزم Hook متوافق مع نسخة Telegram لعرضه داخل البروفايل.", targetUsername, username]];
}

+ (void)showSavedProfiles {
    NSArray<NSDictionary *> *records = [self savedProfileRecords];
    if (!records.count) { [self showMessage:@"لا توجد ملفات محفوظة" message:@"اجلب حساباً ثم اختر تطبيق وحفظ محلياً أولاً."]; return; }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"الملفات المحفوظة" message:@"اختر ملفاً محفوظاً لتحميله وتفعيله." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *record in records) {
        NSString *username = record[@"username"] ?: @"unknown";
        NSString *name = record[@"name"] ?: @"";
        NSString *target = record[@"targetUsername"] ?: @"?";
        NSString *title = name.length ? [NSString stringWithFormat:@"%@  |  @%@ ← @%@", name, target, username] : [NSString stringWithFormat:@"@%@ ← @%@", target, username];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { [self activateSavedProfile:record]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover) { popover.sourceView = GGTopController().view; popover.sourceRect = CGRectMake(CGRectGetMidX(GGTopController().view.bounds), CGRectGetMidY(GGTopController().view.bounds), 1, 1); }
    [self showAlert:sheet];
}

+ (void)showPreview {
    NSString *name = [GGDefaults() stringForKey:kGGName] ?: @"—";
    NSString *bio = [GGDefaults() stringForKey:kGGBio] ?: @"—";
    NSString *message = [NSString stringWithFormat:@"الاسم: %@\n\nالبايو: %@\n\nالصورة: %@", name, bio, [GGDefaults() stringForKey:kGGAvatarPath] ? @"تم تنزيلها" : @"غير متوفرة"];
    UIAlertController *preview = [UIAlertController alertControllerWithTitle:@"معاينة البيانات" message:message preferredStyle:UIAlertControllerStyleAlert];
    [preview addAction:[UIAlertAction actionWithTitle:@"تطبيق وحفظ محلياً" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { [self saveCurrentProfile]; }]];
    [preview addAction:[UIAlertAction actionWithTitle:@"تطبيق مؤقت" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [GGDefaults() setBool:YES forKey:kGGEnabled];
        [self showMessage:@"تم التفعيل محلياً" message:@"تم تحديد البيانات كملف نشط لهذه الجلسة. لن تظهر داخل واجهة البروفايل قبل إضافة Hook المتوافق."];
    }]];
    [preview addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [self showAlert:preview];
}

@end

#pragma mark - Window installation

@interface GGWindowObserver : NSObject
@end
@implementation GGWindowObserver
+ (void)install:(NSNotification *)note { if ([note.object isKindOfClass:UIWindow.class]) [GGMenu installOnWindow:note.object]; }
@end

__attribute__((constructor)) static void GGStart(void) {
    @autoreleasepool {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:GGWindowObserver.class selector:@selector(install:) name:UIWindowDidBecomeKeyNotification object:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *window in ((UIWindowScene *)scene).windows) [GGMenu installOnWindow:window];
            }
        });
    }
}
