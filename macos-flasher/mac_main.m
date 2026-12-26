/* SPDX-License-Identifier: GPL-2.0 */
/* BootWeb macOS 一键刷机工具（Cocoa GUI）。
 * 与 windows-flasher/win_main.c 功能对齐，底层复用 flasher_core.c。 */

#import <Cocoa/Cocoa.h>
#import <pthread.h>
#import "flasher_core.h"

#define kCtrlIP      101
#define kCtrlPort    102
#define kCtrlUser    103
#define kCtrlPass    104
#define kBtnCheck    105
#define kBtnInstall  106
#define kBtnBootweb  107
#define kProgress    108
#define kStageLabel  109
#define kLogView     110

typedef enum {
	ACT_CHECK = 1,
	ACT_INSTALL = 2,
	ACT_BOOTWEB = 3,
} FlasherAction;

typedef struct {
	FlasherAction action;
	struct flasher_config cfg;
} FlasherJob;

@interface FlasherAppDelegate : NSObject <NSApplicationDelegate>

@property (nonatomic, strong) NSWindow   *window;
@property (nonatomic, strong) NSTextField *ipField;
@property (nonatomic, strong) NSTextField *portField;
@property (nonatomic, strong) NSTextField *userField;
@property (nonatomic, strong) NSTextField *passField;
@property (nonatomic, strong) NSButton   *checkBtn;
@property (nonatomic, strong) NSButton   *installBtn;
@property (nonatomic, strong) NSButton   *bootwebBtn;
@property (nonatomic, strong) NSProgressIndicator *progress;
@property (nonatomic, strong) NSTextField *stageLabel;
@property (nonatomic, strong) NSTextView   *logView;
@property (nonatomic, assign, getter=isBusy) BOOL busy;

- (void)appendLog:(NSString *)text;
- (void)setProgress:(int)pct stage:(NSString *)stage;
- (void)setBusy:(BOOL)busy;
- (void)startAction:(FlasherAction)action;
- (struct flasher_config)readConfigFromUI;

@end

static FlasherAppDelegate *gDelegate = nil;

/* flasher_core C 回调，在后台线程触发，通过 GCD 调回主线程更新 UI。 */
static void cb_log(void *ctx, const char *utf8_line)
{
	FlasherAppDelegate *d = (__bridge FlasherAppDelegate *)ctx;
	if (!d || !utf8_line)
		return;
	dispatch_async(dispatch_get_main_queue(), ^{
		[d appendLog:[NSString stringWithUTF8String:utf8_line]];
	});
}

static void cb_prog(void *ctx, int pct, const char *utf8_stage)
{
	FlasherAppDelegate *d = (__bridge FlasherAppDelegate *)ctx;
	if (!d)
		return;
	NSString *stage = utf8_stage ? [NSString stringWithUTF8String:utf8_stage] : @"";
	dispatch_async(dispatch_get_main_queue(), ^{
		[d setProgress:pct stage:stage];
	});
}

static void *worker_thread(void *arg)
{
	FlasherJob *job = (FlasherJob *)arg;
	struct flasher_callbacks cb;
	int rc = -1;
	int state = FLASHER_STATE_OEM;

	cb.ctx = (__bridge void *)gDelegate;
	cb.log = cb_log;
	cb.progress = cb_prog;

	if (job->action == ACT_CHECK) {
		rc = flasher_check_status(&job->cfg, &cb, &state);
	} else if (job->action == ACT_INSTALL) {
		rc = flasher_install_bootweb(&job->cfg, &cb);
	} else if (job->action == ACT_BOOTWEB) {
		rc = flasher_enter_bootweb(&job->cfg, &cb);
	}

	dispatch_async(dispatch_get_main_queue(), ^{
		[gDelegate setBusy:NO];
		if (rc == 0 && (job->action == ACT_INSTALL || job->action == ACT_BOOTWEB)) {
			NSString *host = [NSString stringWithUTF8String:job->cfg.host];
			NSString *msg = [NSString stringWithFormat:
				@"BootWeb 网页恢复控制台（http://%@/）已就绪！\n\n是否立即在浏览器中打开页面刷入固件？", host];
			NSAlert *alert = [[NSAlert alloc] init];
			[alert setMessageText:@"操作完成"];
			[alert setInformativeText:msg];
			[alert addButtonWithTitle:@"打开浏览器"];
			[alert addButtonWithTitle:@"稍后"];
			if ([alert runModal] == NSAlertFirstButtonReturn) {
				NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@/", host]];
				[[NSWorkspace sharedWorkspace] openURL:url];
			}
		} else if (rc != 0) {
			NSAlert *alert = [[NSAlert alloc] init];
			[alert setMessageText:@"操作失败"];
			[alert setInformativeText:@"请查看下方日志中的具体报错信息。"];
			[alert addButtonWithTitle:@"确定"];
			[alert setAlertStyle:NSAlertStyleWarning];
			[alert runModal];
		}
		free(job);
	});
	return NULL;
}

@implementation FlasherAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
	gDelegate = self;

	NSRect frame = NSMakeRect(0, 0, 720, 470);
	self.window = [[NSWindow alloc] initWithContentRect:frame
		styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable)
		backing:NSBackingStoreBuffered defer:NO];
	[self.window setTitle:@"BootWeb 网页版 U-Boot 刷机工具（macOS）"];
	[self.window center];
	[self.window setReleasedWhenClosed:NO];

	NSView *content = self.window.contentView;
	CGFloat x = 18, y = 418, w, h;

	/* 第一行：IP / 端口 / 用户 / 密码 */
	w = 70; h = 20;
	NSTextField *lbl = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[lbl setStringValue:@"设备 IP："]; [lbl setBezeled:NO]; [lbl setDrawsBackground:NO];
	[lbl setEditable:NO]; [lbl setSelectable:NO]; [content addSubview:lbl];

	x = 90; w = 130; h = 24;
	self.ipField = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y - 2, w, h)];
	[self.ipField setStringValue:@"192.168.1.1"]; [content addSubview:self.ipField];

	x = 238; w = 88;
	lbl = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[lbl setStringValue:@"Telnet 端口："]; [lbl setBezeled:NO]; [lbl setDrawsBackground:NO];
	[lbl setEditable:NO]; [lbl setSelectable:NO]; [content addSubview:lbl];

	x = 330; w = 60;
	self.portField = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y - 2, w, h)];
	[self.portField setStringValue:@"23"]; [content addSubview:self.portField];

	x = 408; w = 58;
	lbl = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[lbl setStringValue:@"用户名："]; [lbl setBezeled:NO]; [lbl setDrawsBackground:NO];
	[lbl setEditable:NO]; [lbl setSelectable:NO]; [content addSubview:lbl];

	x = 470; w = 80;
	self.userField = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y - 2, w, h)];
	[self.userField setStringValue:@"root"]; [content addSubview:self.userField];

	x = 568; w = 46;
	lbl = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[lbl setStringValue:@"密码："]; [lbl setBezeled:NO]; [lbl setDrawsBackground:NO];
	[lbl setEditable:NO]; [lbl setSelectable:NO]; [content addSubview:lbl];

	x = 618; w = 92;
	self.passField = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y - 2, w, h)];
	[self.passField setStringValue:@"Zte521"]; [content addSubview:self.passField];

	/* 第二行：三个按钮 */
	y = 358;
	w = 170; h = 36;
	self.checkBtn = [[NSButton alloc] initWithFrame:NSMakeRect(18, y, w, h)];
	[self.checkBtn setTitle:@"检测设备状态"];
	[self.checkBtn setTarget:self];
	[self.checkBtn setAction:@selector(onCheck:)];
	[self.checkBtn setBezelStyle:NSBezelStyleRounded];
	[content addSubview:self.checkBtn];

	x = 206; w = 280;
	self.installBtn = [[NSButton alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[self.installBtn setTitle:@"一键刷入 BootWeb 引导"];
	[self.installBtn setTarget:self];
	[self.installBtn setAction:@selector(onInstall:)];
	[self.installBtn setBezelStyle:NSBezelStyleRounded];
	[self.installBtn setKeyEquivalent:@"\r"]; /* 回车触发默认按钮 */
	[content addSubview:self.installBtn];

	x = 504; w = 196;
	self.bootwebBtn = [[NSButton alloc] initWithFrame:NSMakeRect(x, y, w, h)];
	[self.bootwebBtn setTitle:@"原厂重启进 BootWeb"];
	[self.bootwebBtn setTarget:self];
	[self.bootwebBtn setAction:@selector(onBootweb:)];
	[self.bootwebBtn setBezelStyle:NSBezelStyleRounded];
	[content addSubview:self.bootwebBtn];

	/* 状态行 */
	y = 308; w = 682; h = 18;
	self.stageLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(18, y, w, h)];
	[self.stageLabel setStringValue:@"就绪：请先用网线直连已开启 Telnet 的设备。"];
	[self.stageLabel setBezeled:NO]; [self.stageLabel setDrawsBackground:NO];
	[self.stageLabel setEditable:NO]; [self.stageLabel setSelectable:NO];
	[self.window.contentView addSubview:self.stageLabel];

	/* 进度条 */
	y = 282; w = 682; h = 18;
	self.progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(18, y, w, h)];
	[self.progress setStyle:NSProgressIndicatorStyleBar];
	[self.progress setMinValue:0];
	[self.progress setMaxValue:100];
	[self.progress setDoubleValue:0];
	[self.progress setIndeterminate:NO];
	[content addSubview:self.progress];

	/* 日志区 */
	y = 18; w = 682; h = 256;
	NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(18, y, w, h)];
	[scroll setBorderType:NSBezelBorder];
	[scroll setHasVerticalScroller:YES];
	[scroll setAutohidesScrollers:NO];
	self.logView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, w - 20, h)];
	[self.logView setEditable:NO];
	[self.logView setSelectable:YES];
	[self.logView setFont:[NSFont systemFontOfSize:12]];
	[self.logView setBackgroundColor:[NSColor controlBackgroundColor]];
	[scroll setDocumentView:self.logView];
	[content addSubview:scroll];

	[self.window makeKeyAndOrderFront:nil];
	[NSApp activateIgnoringOtherApps:YES];

	[self appendLog:@"欢迎使用 BootWeb 一键刷机工具（macOS）"];
	[self appendLog:@"说明：本工具仅免拆刷入网页版 U-Boot (BootWeb)，刷完自动打开恢复页面，请在该页面自行上传 OpenWrt 固件。"];
	[self appendLog:@"支持型号如下：（更多机型添加中）"];
	[self appendLog:@"ZX279131 : F7610 / F7610U / F4610U / F7610M0"];
	[self appendLog:@"ZX279132 : G7615 (移动/电信) / HX5-FM1Pro"];
	[self appendLog:@"ZX279133 : G7615AV5 / G7611V2 / G7715V5 / G7716V6 / CMCC FXM6000"];
}

- (void)appendLog:(NSString *)text
{
	NSMutableString *buf = [self.logView string] ? [NSMutableString stringWithString:self.logView.string] : [NSMutableString string];
	if (buf.length > 0)
		[buf appendString:@"\n"];
	[buf appendString:text];
	[self.logView setString:buf];
	[self.logView scrollToEndOfDocument:nil];
}

- (void)setProgress:(int)pct stage:(NSString *)stage
{
	[self.progress setDoubleValue:(double)pct];
	if (stage.length > 0)
		[self.stageLabel setStringValue:stage];
}

- (void)setBusy:(BOOL)busy
{
	_busy = busy;
	self.checkBtn.enabled = !busy;
	self.installBtn.enabled = !busy;
	self.bootwebBtn.enabled = !busy;
}

- (struct flasher_config)readConfigFromUI
{
	struct flasher_config cfg;
	memset(&cfg, 0, sizeof(cfg));

	snprintf(cfg.host, sizeof(cfg.host), "%s", [self.ipField.stringValue UTF8String]);
	snprintf(cfg.user, sizeof(cfg.user), "%s", [self.userField.stringValue UTF8String]);
	snprintf(cfg.pass, sizeof(cfg.pass), "%s", [self.passField.stringValue UTF8String]);

	NSInteger port = [self.portField.stringValue integerValue];
	cfg.port = (port > 0) ? (int)port : 23;
	return cfg;
}

- (void)startAction:(FlasherAction)action
{
	if (self.isBusy)
		return;

	FlasherJob *job = calloc(1, sizeof(*job));
	if (!job)
		return;
	job->action = action;
	job->cfg = [self readConfigFromUI];

	if (action == ACT_INSTALL) {
		NSAlert *alert = [[NSAlert alloc] init];
		[alert setMessageText:@"确认将网页版 U-Boot (BootWeb) 刷入当前设备吗？"];
		[alert setInformativeText:
		 @"• 仅写入空闲分区 mtd6 并配置 U-Boot 引导项，原厂分区与 U-Boot 代码主体保持不动。\n"
		 @"• 本工具不直接刷写系统固件；刷入完成后约 20~25 秒自动进入 BootWeb 网页台。\n"
		 @"• 届时可在浏览器中自行选择 OpenWrt 固件上传刷入，刷写期间切勿断电。"];
		[alert addButtonWithTitle:@"确定"];
		[alert addButtonWithTitle:@"取消"];
		[alert setAlertStyle:NSAlertStyleInformational];
		if ([alert runModal] != NSAlertFirstButtonReturn) {
			free(job);
			return;
		}
	}

	[self setBusy:YES];
	[self.progress setDoubleValue:0];
	[self.stageLabel setStringValue:@"正在执行操作……"];

	pthread_t tid;
	if (pthread_create(&tid, NULL, worker_thread, job) != 0) {
		[self setBusy:NO];
		free(job);
	}
	pthread_detach(tid);
}

- (IBAction)onCheck:(id)sender
{
	[self startAction:ACT_CHECK];
}

- (IBAction)onInstall:(id)sender
{
	[self startAction:ACT_INSTALL];
}

- (IBAction)onBootweb:(id)sender
{
	[self startAction:ACT_BOOTWEB];
}

@end

int main(int argc, char *argv[])
{
	(void)argc;
	(void)argv;
	@autoreleasepool {
		NSApplication *app = [NSApplication sharedApplication];
		FlasherAppDelegate *delegate = [[FlasherAppDelegate alloc] init];
		[app setDelegate:delegate];
		[app run];
	}
	return 0;
}
