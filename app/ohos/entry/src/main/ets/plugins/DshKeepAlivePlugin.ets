/**
 * 生成期间的保活插件 —— Flutter MethodChannel `dsh/keepalive`。
 *
 * 对齐安卓的 KeepAliveService（dataSync 前台服务）：只在**流式生成**期间
 * 挂一个「数据传输」长时任务，生成收尾由 Dart 侧（ChatState._syncKeepAlive）
 * 立刻撤。不是常驻后台连接——手机切后台后系统会冻结进程、掐 socket，
 * 这里要做的是让一轮几分钟的生成别被掐断。
 *
 * 鸿蒙口径：
 * - `backgroundTaskManager.startBackgroundRunning(ctx, BackgroundMode.DATA_TRANSFER, wantAgent)`；
 * - 权限 `ohos.permission.KEEP_BACKGROUND_RUNNING` + module.json5 的
 *   `backgroundModes: ["dataTransfer"]`（缺任一 startBackgroundRunning 直接抛）；
 * - 通知由系统长时任务自己出（「正在运行」），不再自建通知。
 *
 * 方法：setActive({active, title}) / status → {supported, active}。
 */

import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent } from '@kit.AbilityKit';
import {
  AbilityAware,
  AbilityPluginBinding,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import { Dlog } from '../platform/Dlog';

export default class DshKeepAlivePlugin implements FlutterPlugin, AbilityAware {
  private channel: MethodChannel | null = null;
  private uiContext: common.UIAbilityContext | null = null;
  private running: boolean = false;

  getUniqueClassName(): string {
    return 'DshKeepAlivePlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'dsh/keepalive');
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.handle(call, result);
      }
    });
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    this.uiContext = binding.getAbility().context as common.UIAbilityContext;
  }

  onDetachedFromAbility(): void {
    this.uiContext = null;
  }

  private handle(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'setActive':
        this.setActive(call, result);
        break;
      case 'status':
        this.reportStatus(result);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  private reportStatus(result: MethodResult): void {
    const map: Map<string, Object> = new Map<string, Object>();
    map.set('supported', true);
    map.set('active', this.running);
    result.success(map);
  }

  /** 开/关长时任务；失败回 false（保活挂不上不能拖垮发送流程）。 */
  private setActive(call: MethodCall, result: MethodResult): void {
    const args = call.args as Map<Object, Object>;
    const raw = args.get('active');
    const active: boolean = raw === true;
    if (active === this.running) {
      result.success(this.running);
      return;
    }
    const ctx: common.UIAbilityContext | null = this.uiContext;
    if (ctx === null) {
      result.success(false);
      return;
    }
    if (!active) {
      this.stop(ctx);
      result.success(true);
      return;
    }
    this.start(ctx)
      .then((ok: boolean) => {
        this.running = ok;
        result.success(ok);
      })
      .catch((e: Object) => {
        this.running = false;
        Dlog.warn('keepalive start failed: ' + JSON.stringify(e));
        result.success(false);
      });
  }

  private async start(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      // 点通知回到本应用（长时任务的通知由系统出，wantAgent 决定点它去哪）。
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: ctx.abilityInfo.bundleName,
            abilityName: ctx.abilityInfo.name
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: wantAgent.WantAgent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(
        ctx,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER,
        agent
      );
      return true;
    } catch (e) {
      Dlog.warn('startBackgroundRunning failed: ' + JSON.stringify(e));
      return false;
    }
  }

  private stop(ctx: common.UIAbilityContext): void {
    this.running = false;
    try {
      backgroundTaskManager.stopBackgroundRunning(ctx).catch((e: Object) => {
        Dlog.warn('stopBackgroundRunning failed: ' + JSON.stringify(e));
      });
    } catch (e) {
      Dlog.warn('stopBackgroundRunning threw: ' + JSON.stringify(e));
    }
  }
}
