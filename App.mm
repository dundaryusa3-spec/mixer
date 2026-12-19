#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
int renderSong(const char*,const char*,const char*,bool);
static NSFileManager *fm(){return NSFileManager.defaultManager;}
static NSURL *directory(NSSearchPathDirectory type,NSString *name){
    NSURL *url=[[[fm() URLsForDirectory:type inDomains:NSUserDomainMask] firstObject] URLByAppendingPathComponent:name isDirectory:YES];
    [fm() createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:nullptr];
    return url;
}
static BOOL valid(NSURL *url, NSDictionary *item){
    if([fm() attributesOfItemAtPath:url.path error:nullptr].fileSize!=[item[@"size"] unsignedLongLongValue])return NO;
    NSInputStream *stream=[NSInputStream inputStreamWithURL:url];
    [stream open];
    CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
    uint8_t buf[65536]; NSInteger n;
    while((n=[stream read:buf maxLength:sizeof(buf)])>0)CC_SHA256_Update(&ctx,buf,(CC_LONG)n);
    [stream close];
    if(n<0)return NO;
    unsigned char digest[32];CC_SHA256_Final(digest,&ctx);
    NSMutableString *hex=[NSMutableString string];
    for(int i=0;i<32;i++)[hex appendFormat:@"%02x",digest[i]];
    return [hex isEqual:item[@"hash"]];
}
@interface Phone : UIViewController<WKScriptMessageHandlerWithReply,WKNavigationDelegate>
@property(nonatomic,strong) NSURL *models,*site,*tracks;
@property(nonatomic,strong) NSArray *files;
@property(nonatomic,strong) WKWebView *web;
@property(nonatomic,strong) UIAlertController *progress;
@property(nonatomic) BOOL busy;
@end
@implementation Phone
-(void)viewDidLoad{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle=UIUserInterfaceStyleLight; self.view.backgroundColor=[UIColor colorWithRed:1 green:0.953 blue:0.953 alpha:1];
    self.site=directory(NSApplicationSupportDirectory,@"Player");
    self.models=directory(NSApplicationSupportDirectory,@"Models");
    [self.models setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nullptr];
    self.tracks=directory(NSDocumentDirectory,@"Music");
    NSURL *bundle=NSBundle.mainBundle.resourceURL;
    self.files=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[bundle URLByAppendingPathComponent:@"models.json"]] options:0 error:nullptr];
    NSURL *ui=[self.site URLByAppendingPathComponent:@"ui"];
    [fm() removeItemAtURL:ui error:nullptr];
    [fm() copyItemAtURL:[bundle URLByAppendingPathComponent:@"site"] toURL:ui error:nullptr];
    WKWebViewConfiguration *cfg=[WKWebViewConfiguration new];
    cfg.allowsInlineMediaPlayback=YES;
    cfg.mediaTypesRequiringUserActionForPlayback=WKAudiovisualMediaTypeNone;
    [cfg.userContentController addScriptMessageHandlerWithReply:self contentWorld:WKContentWorld.pageWorld name:@"ace"];
    self.web=[[WKWebView alloc]initWithFrame:CGRectZero configuration:cfg];
    self.web.navigationDelegate=self;
    [self.view addSubview:self.web];
    [self.web loadFileURL:[ui URLByAppendingPathComponent:@"index.html"] allowingReadAccessToURL:self.site];
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nullptr];
}
-(void)viewDidLayoutSubviews{
    [super viewDidLayoutSubviews];
    self.web.frame=self.view.safeAreaLayoutGuide.layoutFrame;
}
-(void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)a decisionHandler:(void (^)(WKNavigationActionPolicy))handler{
    handler(a.request.URL.isFileURL && [a.request.URL.lastPathComponent isEqual:@"index.html"]?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);
}
-(void)viewDidAppear:(BOOL)animated{
    [super viewDidAppear:animated];
    [self prepare:0];
}
-(void)prepare:(NSUInteger)i{
    while(i<self.files.count){
        NSDictionary *item=self.files[i];
        if([fm() attributesOfItemAtPath:[[self.models URLByAppendingPathComponent:item[@"name"]] path] error:nullptr].fileSize!=[item[@"size"] unsignedLongLongValue])break;
        i++;
    }
    if(i==self.files.count){
        [self.progress dismissViewControllerAnimated:YES completion:nil];self.progress=nil;
        UIApplication.sharedApplication.idleTimerDisabled=NO;
        return;
    }
    if(!self.progress){
        UIAlertController *ask=[UIAlertController alertControllerWithTitle:@"ACE-Step 1.5 · Turbo Q6_K" message:@"Download 3.80 GB for local generation? Keep the app open on Wi-Fi." preferredStyle:UIAlertControllerStyleAlert];
        [ask addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
        [ask addAction:[UIAlertAction actionWithTitle:@"Download" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            self.progress=[UIAlertController alertControllerWithTitle:@"Installing models" message:@"Connecting…" preferredStyle:UIAlertControllerStyleAlert];
            [self presentViewController:self.progress animated:YES completion:^{[self prepare:i];}];
        }]];
        [self presentViewController:ask animated:YES completion:nil];return;
    }
    UIApplication.sharedApplication.idleTimerDisabled=YES;
    NSDictionary *item=self.files[i];
    self.progress.message=[NSString stringWithFormat:@"%lu / %lu\n%@",(unsigned long)i+1,(unsigned long)self.files.count,item[@"name"]];
    NSURL *dest=[self.models URLByAppendingPathComponent:item[@"name"]];
    NSURLSessionDownloadTask *task=[NSURLSession.sharedSession downloadTaskWithURL:[NSURL URLWithString:item[@"url"]] completionHandler:^(NSURL *temp,NSURLResponse *response,NSError *err){
        BOOL ok=temp && [(NSHTTPURLResponse*)response statusCode]==200 && valid(temp,item);
        if(ok){
            [fm() removeItemAtURL:dest error:nullptr];
            ok=[fm() moveItemAtURL:temp toURL:dest error:&err];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(ok){[self prepare:i+1];return;}
            UIApplication.sharedApplication.idleTimerDisabled=NO;
            [self.progress dismissViewControllerAnimated:YES completion:^{
                self.progress=nil;
                UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Model download failed" message:err.localizedDescription?:@"File verification failed." preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"Retry" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){[self prepare:i];}]];
                [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }];
        });
    }];
    [task resume];
}
-(void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id,NSString *))reply{
    if(!message.frameInfo.isMainFrame||!message.frameInfo.request.URL.isFileURL||![message.body isKindOfClass:NSDictionary.class]||self.busy){reply(nil,@"Unavailable");return;}
    NSDictionary *body=message.body;
    NSString *uuid=body[@"id"]?:body[@"remove"], *ext=body[@"ext"];
    if(![uuid isKindOfClass:NSString.class]||![[NSUUID alloc]initWithUUIDString:uuid]||![@[@"wav",@"mp3"] containsObject:ext]){reply(nil,@"Invalid track");return;}
    NSString *name=[uuid stringByAppendingPathExtension:ext];
    NSURL *out=[self.tracks URLByAppendingPathComponent:name], *local=[self.site URLByAppendingPathComponent:name];
    if(body[@"remove"]){for(NSURL *url in @[out,local]){if([fm() fileExistsAtPath:url.path] && ![fm() removeItemAtURL:url error:nullptr]){reply(nil,@"Cannot remove audio");return;}}reply(@YES,nil);return;}
    for(NSDictionary *file in self.files)if(![fm() fileExistsAtPath:[self.models URLByAppendingPathComponent:file[@"name"]].path]){
        reply(nil,@"Download models first");[self prepare:0];return;
    }
    if(![body[@"request"] isKindOfClass:NSDictionary.class]){reply(nil,@"Invalid request");return;}
    NSData *data=[NSJSONSerialization dataWithJSONObject:body[@"request"] options:0 error:nullptr];
    NSString *json=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
    if(!json||data.length>65536){reply(nil,@"Invalid prompt");return;}
    self.busy=YES;UIApplication.sharedApplication.idleTimerDisabled=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        int code=renderSong(self.models.fileSystemRepresentation,json.UTF8String,out.fileSystemRepresentation,[body[@"thinking"] boolValue]);
        BOOL ready=code==0 && ([fm() linkItemAtURL:out toURL:local error:nullptr]||[fm() copyItemAtURL:out toURL:local error:nullptr]);
        dispatch_async(dispatch_get_main_queue(),^{
            self.busy=NO;UIApplication.sharedApplication.idleTimerDisabled=NO;
            if(ready)reply([@"../" stringByAppendingString:name],nil);
            else reply(nil,[NSString stringWithFormat:@"ACE-Step error %d",code]);
        });
    });
}
@end
@interface App : UIResponder<UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation App
-(BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options{
    self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController=[Phone new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(App.class));}}
