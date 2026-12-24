#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <QuartzCore/QuartzCore.h>

static BOOL turboFPS = NO;
static BOOL freezeActif = NO;
static int32_t valeurFreeze = 0;
static UIView *menuPanel = nil;
static UITextField *champValeur = nil;
static UILabel *labelStatut = nil;
static NSTimer *timerFreeze = nil;

// --- TON SCANNER CORRIGE ---
#define MAX_RES 1000000
#define BLOC (1024 * 1024)
static NSMutableData *res = nil;
static NSUInteger nbRes(void) { return res ? res.length / sizeof(vm_address_t) : 0; }

static void rechercherValeur(int32_t cible, BOOL affiner) {
    mach_port_t task = mach_task_self();
    NSMutableData *nouveau = [NSMutableData data];
    if (affiner) {
        if (!res || nbRes() == 0) { res = nouveau; return; }
        NSData *ancien = [res copy];
        const vm_address_t *a = (const vm_address_t *)ancien.bytes;
        NSUInteger total = ancien.length / sizeof(vm_address_t);
        for (NSUInteger i = 0; i < total; i++) {
            int32_t v = 0; vm_size_t lu = 0;
            if (vm_read_overwrite(task, a[i], 4, (vm_address_t)&v, &lu) == KERN_SUCCESS && lu == 4 && v == cible)
                [nouveau appendBytes:&a[i] length:sizeof(a[i])];
        }
    } else {
        uint8_t *buf = (uint8_t *)malloc(BLOC);
        if (!buf) return;
        vm_address_t addr = 0; vm_size_t size = 0;
        while (nouveau.length / sizeof(vm_address_t) < MAX_RES) {
            vm_region_basic_info_data_64_t info;
            mach_msg_type_number_t n = VM_REGION_BASIC_INFO_COUNT_64;
            mach_port_t obj = MACH_PORT_NULL;
            if (vm_region_64(task, &addr, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &n, &obj) != KERN_SUCCESS) break;
            if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
            if (size == 0) break;
            vm_address_t next = addr + size;
            if (next <= addr) break;
            if ((info.protection & VM_PROT_READ) && (info.protection & VM_PROT_WRITE)) {
                for (vm_size_t off = 0; off < size; off += BLOC) {
                    vm_size_t lu = 0, len = MIN((vm_size_t)BLOC, size - off);
                    if (vm_read_overwrite(task, addr + off, len, (vm_address_t)buf, &lu) != KERN_SUCCESS) continue;
                    for (vm_size_t i = 0; i + 4 <= lu; i += 4) {
                        vm_address_t x = addr + off + i;
                        if (x >= (vm_address_t)buf && x < (vm_address_t)buf + BLOC) continue;
                        if (*(int32_t *)(buf + i) == cible) {
                            [nouveau appendBytes:&x length:sizeof(x)];
                            if (nouveau.length / sizeof(x) >= MAX_RES) break;
                        }
                    }
                    if (nouveau.length / sizeof(vm_address_t) >= MAX_RES) break;
                }
            }
            addr = next;
        }
        free(buf);
    }
    res = nouveau;
}

static void modifierValeurs(int32_t v) {
    if (!res || nbRes() == 0) return;
    const vm_address_t *a = (const vm_address_t *)res.bytes;
    NSUInteger total = nbRes();
    for (NSUInteger i = 0; i < total; i++) {
        vm_protect(mach_task_self(), a[i], 4, NO, VM_PROT_READ | VM_PROT_WRITE);
        vm_write(mach_task_self(), a[i], (vm_offset_t)&v, sizeof(v));
    }
}

// --- FORCE 120 FPS ---
%hook CADisplayLink
- (void)setPreferredFramesPerSecond:(NSInteger)fps { %orig(turboFPS ? 120 : fps); }
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    if (turboFPS) { range.minimum = 80; range.maximum = 120; range.preferred = 120; }
    %orig(range);
}
%end

%hook UIScreen
- (NSInteger)maximumFramesPerSecond { return turboFPS ? 120 : %orig; }
%end

// --- MENU ---
%hook UIWindow
- (void)makeKeyAndVisible {
    %orig;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2.5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.frame = CGRectMake(25, 110, 80, 38);
            btn.backgroundColor = [UIColor colorWithRed:0.05 green:0.45 blue:0.95 alpha:0.95];
            btn.layer.cornerRadius = 19; btn.layer.borderWidth = 1.5;
            btn.layer.borderColor = [UIColor whiteColor].CGColor;
            [btn setTitle:@"DLS 19+" forState:UIControlStateNormal];
            btn.titleLabel.font = [UIFont boldSystemFontOfSize:13];
            [btn addTarget:self action:@selector(ouvrirFermerMenu) forControlEvents:UIControlEventTouchUpInside];
            [btn addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(deplacerBouton:)]];
            [self addSubview:btn];

            menuPanel = [[UIView alloc] initWithFrame:CGRectMake(30, 160, 280, 300)];
            menuPanel.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.97];
            menuPanel.layer.cornerRadius = 14; menuPanel.layer.borderWidth = 1.5;
            menuPanel.layer.borderColor = [UIColor colorWithRed:0.05 green:0.45 blue:0.95 alpha:1].CGColor;
            menuPanel.hidden = YES;

            UILabel *titre = [[UILabel alloc] initWithFrame:CGRectMake(0,8,280,24)];
            titre.text = @"DLS 19 - FORCE & SCANNER";
            titre.textColor = [UIColor whiteColor]; titre.textAlignment = NSTextAlignmentCenter;
            titre.font = [UIFont boldSystemFontOfSize:14];
            [menuPanel addSubview:titre];

            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(15,40,190,28)];
            lbl.text = @"Force 120 FPS"; lbl.textColor = [UIColor whiteColor];
            [menuPanel addSubview:lbl];

            UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(215,38,50,28)];
            [sw addTarget:self action:@selector(basculerFPS:) forControlEvents:UIControlEventValueChanged];
            [menuPanel addSubview:sw];

            champValeur = [[UITextField alloc] initWithFrame:CGRectMake(15,78,250,36)];
            champValeur.backgroundColor = [UIColor whiteColor];
            champValeur.placeholder = @"Montant actuel ex: 500";
            champValeur.keyboardType = UIKeyboardTypeNumberPad;
            champValeur.borderStyle = UITextBorderStyleRoundedRect;
            [menuPanel addSubview:champValeur];

            UIButton *b1 = [UIButton buttonWithType:UIButtonTypeSystem];
            b1.frame = CGRectMake(15,124,120,36); b1.backgroundColor = [UIColor systemBlueColor]; b1.layer.cornerRadius = 8;
            [b1 setTitle:@"1. Chercher" forState:UIControlStateNormal]; [b1 setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b1 addTarget:self action:@selector(actionChercher) forControlEvents:UIControlEventTouchUpInside];
            [menuPanel addSubview:b1];

            UIButton *b2 = [UIButton buttonWithType:UIButtonTypeSystem];
            b2.frame = CGRectMake(145,124,120,36); b2.backgroundColor = [UIColor systemOrangeColor]; b2.layer.cornerRadius = 8;
            [b2 setTitle:@"2. Affiner" forState:UIControlStateNormal]; [b2 setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b2 addTarget:self action:@selector(actionAffiner) forControlEvents:UIControlEventTouchUpInside];
            [menuPanel addSubview:b2];

            UIButton *b3 = [UIButton buttonWithType:UIButtonTypeSystem];
            b3.frame = CGRectMake(15,168,250,38); b3.backgroundColor = [UIColor systemGreenColor]; b3.layer.cornerRadius = 8;
            [b3 setTitle:@"3. Modifier TOUT" forState:UIControlStateNormal]; [b3 setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b3 addTarget:self action:@selector(actionModifier) forControlEvents:UIControlEventTouchUpInside];
            [menuPanel addSubview:b3];

            UIButton *b4 = [UIButton buttonWithType:UIButtonTypeSystem];
            b4.frame = CGRectMake(15,214,250,36); b4.backgroundColor = [UIColor systemPurpleColor]; b4.layer.cornerRadius = 8;
            [b4 setTitle:@"4. Freeze ON/OFF" forState:UIControlStateNormal]; [b4 setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            [b4 addTarget:self action:@selector(actionFreeze) forControlEvents:UIControlEventTouchUpInside];
            [menuPanel addSubview:b4];

            labelStatut = [[UILabel alloc] initWithFrame:CGRectMake(15,258,250,30)];
            labelStatut.text = @"Prêt. Entre ton montant.";
            labelStatut.textColor = [UIColor lightGrayColor];
            labelStatut.textAlignment = NSTextAlignmentCenter;
            labelStatut.font = [UIFont systemFontOfSize:11]; labelStatut.numberOfLines = 2;
            [menuPanel addSubview:labelStatut];

            [self addSubview:menuPanel];
        });
    });
}
%new - (void)deplacerBouton:(UIPanGestureRecognizer *)pan {
    CGPoint t = [pan translationInView:self];
    pan.view.center = CGPointMake(pan.view.center.x+t.x, pan.view.center.y+t.y);
    [pan setTranslation:CGPointZero inView:self];
}
%new - (void)ouvrirFermerMenu { [champValeur resignFirstResponder]; menuPanel.hidden = !menuPanel.hidden; [self bringSubviewToFront:menuPanel]; }
%new - (void)basculerFPS:(UISwitch *)s { turboFPS = s.isOn; labelStatut.text = turboFPS ? @"120 FPS forcé. Redémarre le match." : @"FPS normal"; }
%new - (void)actionChercher {
    [champValeur resignFirstResponder]; if (!champValeur.text.length) return;
    int32_t v = [champValeur.text intValue]; labelStatut.text = @"Recherche...";
    dispatch_async(dispatch_get_global_queue(0,0), ^{ rechercherValeur(v,NO);
        dispatch_async(dispatch_get_main_queue(), ^{ labelStatut.text = [NSString stringWithFormat:@"Trouvé : %lu adresses", (unsigned long)nbRes()]; });
    });
}
%new - (void)actionAffiner {
    [champValeur resignFirstResponder]; if (!champValeur.text.length || nbRes()==0) return;
    int32_t v = [champValeur.text intValue]; labelStatut.text = @"Affinage...";
    dispatch_async(dispatch_get_global_queue(0,0), ^{ rechercherValeur(v,YES);
        dispatch_async(dispatch_get_main_queue(), ^{ labelStatut.text = [NSString stringWithFormat:@"Après affinage : %lu", (unsigned long)nbRes()]; });
    });
}
%new - (void)actionModifier {
    [champValeur resignFirstResponder]; if (!champValeur.text.length || nbRes()==0) return;
    int32_t v = [champValeur.text intValue]; modifierValeurs(v);
    labelStatut.text = [NSString stringWithFormat:@"Forcé %lu adresses en %d", (unsigned long)nbRes(), v];
}
%new - (void)actionFreeze {
    freezeActif = !freezeActif;
    if (freezeActif) {
        valeurFreeze = [champValeur.text intValue];
        timerFreeze = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t){ modifierValeurs(valeurFreeze); }];
        labelStatut.text = [NSString stringWithFormat:@"Freeze ON : %d", valeurFreeze];
    } else { [timerFreeze invalidate]; timerFreeze = nil; labelStatut.text = @"Freeze OFF"; }
}
%end
