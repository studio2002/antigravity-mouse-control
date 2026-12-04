#!/usr/bin/env node
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { spawnSync } from 'node:child_process';

import { fileURLToPath } from 'node:url';

const PLUGIN_ROOT = fileURLToPath(new URL('../', import.meta.url));
const APP_BUNDLE = '/Applications/Antigravity Computer Use.app';
const SOCK_PATH = `/tmp/antigravity-cua-${process.getuid()}/cua.sock`;
const SHOTS_DIR = path.join(
  os.homedir(),
  '.gemini',
  'antigravity',
  'scratch',
  'computer-use-shots'
);

const SERVER_INFO = { name: 'computer-use', version: '1.0.0' };
let nextReqId = 1;

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function pruneOldScreenshots(maxKeep = 40) {
  try {
    if (!fs.existsSync(SHOTS_DIR)) return;
    const files = fs
      .readdirSync(SHOTS_DIR)
      .filter((f) => f.endsWith('.png'))
      .map((f) => {
        const full = path.join(SHOTS_DIR, f);
        return { full, mtimeMs: fs.statSync(full).mtimeMs };
      })
      .sort((a, b) => b.mtimeMs - a.mtimeMs);
    for (const old of files.slice(maxKeep)) {
      try {
        fs.unlinkSync(old.full);
      } catch {
        // ignore
      }
    }
  } catch {
    // ignore
  }
}

function rawSocketCall(method, params = {}, timeoutMs = 25000) {
  return new Promise((resolve, reject) => {
    const id = nextReqId++;
    const client = net.createConnection(SOCK_PATH);
    let buf = '';
    let settled = false;

    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        client.destroy();
        reject(new Error(`Computer Use daemon timed out after ${timeoutMs}ms (${method})`));
      }
    }, timeoutMs);
    timer.unref?.();

    client.on('connect', () => {
      const msg = JSON.stringify({ id, method, params }) + '\n';
      client.write(msg);
    });

    client.on('data', (chunk) => {
      buf += chunk.toString('utf8');
      const nl = buf.indexOf('\n');
      if (nl !== -1 && !settled) {
        settled = true;
        clearTimeout(timer);
        const line = buf.slice(0, nl).trim();
        client.end();
        try {
          resolve(JSON.parse(line));
        } catch (err) {
          reject(new Error(`Invalid JSON from Computer Use daemon: ${err.message}`));
        }
      }
    });

    client.on('error', (err) => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(err);
      }
    });

    client.on('close', () => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error('Computer Use daemon socket closed before replying'));
      }
    });
  });
}

async function ensureDaemonRunning() {
  try {
    const pong = await rawSocketCall('ping', {}, 1200);
    if (pong?.ok) return;
  } catch {
    // Not running yet — launch background app bundle
  }

  if (!fs.existsSync(APP_BUNDLE)) {
    throw new Error(`Antigravity Computer Use.app not found at ${APP_BUNDLE}`);
  }

  spawnSync('/usr/bin/open', ['-g', '-a', APP_BUNDLE, '--env', `PLUGIN_ROOT=${PLUGIN_ROOT}`], {
    stdio: 'ignore',
    timeout: 5000,
  });

  const deadline = Date.now() + 6000;
  let lastErr = null;
  while (Date.now() < deadline) {
    await sleep(140);
    try {
      const pong = await rawSocketCall('ping', {}, 1000);
      if (pong?.ok) return;
    } catch (err) {
      lastErr = err;
    }
  }
  throw new Error(
    `Failed to start Antigravity Computer Use daemon: ${lastErr?.message || 'socket unavailable'}`
  );
}

async function callDaemon(method, params = {}, timeoutMs = 25000) {
  await ensureDaemonRunning();
  return rawSocketCall(method, params, timeoutMs);
}

const TOOLS = [
  {
    name: 'computer_use_status',
    description:
      '检查 macOS Computer Use 服务状态、辅助功能 (Accessibility) 与屏幕录制 (Screen Recording) 权限、显示器逻辑分辨率及当前鼠标位置。首次缺权限时可传 open_panel: true 和 prompt_permissions: true 打开原生授权面板引导用户开启。',
    inputSchema: {
      type: 'object',
      properties: {
        open_panel: {
          type: 'boolean',
          description: '是否弹出 Antigravity Computer Use 原生设置与权限引导窗口（默认 false）。',
        },
        prompt_permissions: {
          type: 'boolean',
          description: '是否触发 macOS 系统辅助功能/屏幕录制授权提示（默认 false）。',
        },
        open_stage: {
          type: 'boolean',
          description: '是否立即打开右下角 120Hz 实时操控画中画监控小窗（默认 false；执行任务时会自动弹出）。',
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_list_apps',
    description:
      '列出当前正在运行的 Mac 桌面应用及其可见窗口（包含 Bundle ID、应用名、窗口标题与逻辑尺寸坐标）；可选同时列出本机已安装应用。',
    inputSchema: {
      type: 'object',
      properties: {
        include_installed: {
          type: 'boolean',
          description: '是否同时列出 /Applications 中未运行的已安装应用（默认 false）。',
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_get_app_state',
    description:
      '【推荐首选 — 类 GPT Computer Use 窗口级模式】获取指定 Mac 应用的当前界面状态：若应用未启动会自动启动，返回带元素编号 [1],[2]... 的无障碍树（默认增量 Diff）以及 1:1 逻辑点缩放的应用窗口截图。后续可直接用 element_index 或窗口内相对坐标 (x, y) 点击、输入、滚动。',
    inputSchema: {
      type: 'object',
      properties: {
        app: {
          type: 'string',
          description: '目标应用的名称（如 "Notes"、"备忘录"、"Safari"、"微信"）或 Bundle ID（如 "com.apple.Notes"）。',
        },
        launch_if_needed: {
          type: 'boolean',
          description: '应用未运行时是否自动启动（默认 true）。',
        },
        activate: {
          type: 'boolean',
          description: '截图前是否将目标窗口置于最前（默认 false；若窗口被最小化会自动恢复）。',
        },
        include_screenshot: {
          type: 'boolean',
          description: '是否截取目标应用窗口画面（默认 true）。',
        },
        disable_diff: {
          type: 'boolean',
          description: '是否返回完整无障碍元素树而非增量 Diff（默认 false）。',
        },
        draw_elements: {
          type: 'boolean',
          description: '是否在窗口截图上叠加绘制红色元素编号框 [1],[2]...（适合自绘 UI / Canvas 软件，默认 false）。',
        },
        inline_image: {
          type: 'boolean',
          description: '是否在工具返回中直接内联图片内容（默认 true）。',
        },
      },
      required: ['app'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_get_desktop_state',
    description:
      '【全屏桌面接管模式】截取完整显示器画面（已按 1:1 逻辑点缩放，图片像素 (x, y) 与全局鼠标坐标完全一致），适合操作顶部菜单栏、程序坞 Dock、系统弹窗、Spotlight 或跨软件协同操作。',
    inputSchema: {
      type: 'object',
      properties: {
        display_index: {
          type: 'number',
          description: '显示器序号，主屏幕为 1（默认 1）。',
        },
        draw_cursor: {
          type: 'boolean',
          description: '是否在截图中标出当前鼠标十字位置（默认 true）。',
        },
        draw_grid: {
          type: 'boolean',
          description: '是否叠加每 100pt 的坐标网格标尺辅助精确定位（默认 false）。',
        },
        inline_image: {
          type: 'boolean',
          description: '是否在工具返回中直接内联图片内容（默认 true）。',
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_click',
    description:
      '执行鼠标点击（左键/右键/中键、单击/双击/三击、修饰键组合）。支持三种定位：① 传 app + element_index 点击无障碍元素；② 传 app + x, y 点击应用窗口截图内的相对坐标；③ 不传 app 只传 x, y 点击全屏桌面全局坐标（都不传则点击当前光标处）。',
    inputSchema: {
      type: 'object',
      properties: {
        app: {
          type: 'string',
          description: '可选：目标应用名或 Bundle ID。提供时 element_index 与 (x, y) 均相对于该应用窗口；省略时 (x, y) 为全屏全局坐标。',
        },
        element_index: {
          type: 'number',
          description: '可选：computer_use_get_app_state 返回的元素编号（如 12）。优先推荐此方式。',
        },
        x: {
          type: 'number',
          description: '可选：横坐标（有 app 时为窗口截图内 X，无 app 时为全屏截图 X）。',
        },
        y: {
          type: 'number',
          description: '可选：纵坐标（有 app 时为窗口截图内 Y，无 app 时为全屏截图 Y）。',
        },
        mouse_button: {
          type: 'string',
          enum: ['left', 'right', 'middle'],
          description: '鼠标按键：left（默认）、right（右键菜单）、middle。',
        },
        click_count: {
          type: 'number',
          description: '点击次数：1 单击（默认）、2 双击、3 三击。',
        },
        key: {
          type: 'string',
          description: '可选：点击期间按住的修饰键（如 "cmd"、"shift"、"alt"、"cmd+shift"）。',
        },
        duration_ms: {
          type: 'number',
          description: '可选：按下保持毫秒数（默认 25，长按菜单可设 500-800）。',
        },
        prefer_ax: {
          type: 'boolean',
          description: '可选：当使用 element_index 左键单击时，是否优先通过无障碍 AXPress 触发而不移动物理鼠标（默认 false）。',
        },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_move',
    description:
      '平滑移动鼠标光标（悬停触发菜单、预览提示或定位光标）。可传 app + element_index、app + (x, y)、全屏 (x, y) 或相对偏移 (dx, dy)。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '可选：目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可选：移动到指定元素中心。' },
        x: { type: 'number', description: '可选：目标横坐标。' },
        y: { type: 'number', description: '可选：目标纵坐标。' },
        dx: { type: 'number', description: '可选：相对当前光标的水平偏移。' },
        dy: { type: 'number', description: '可选：相对当前光标的垂直偏移。' },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_drag',
    description:
      '按住鼠标左键平滑拖拽（拖动滑块、框选区域、移动窗口、跨应用拖拽文件）。传 app 时坐标相对于该应用窗口；省略 app 时为全屏全局坐标。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '可选：目标应用名或 Bundle ID（跨软件拖拽请省略）。' },
        from_x: { type: 'number', description: '起点 X 坐标。' },
        from_y: { type: 'number', description: '起点 Y 坐标。' },
        to_x: { type: 'number', description: '终点 X 坐标。' },
        to_y: { type: 'number', description: '终点 Y 坐标。' },
        path: {
          type: 'array',
          items: {
            type: 'object',
            properties: {
              x: { type: 'number' },
              y: { type: 'number' },
            },
            required: ['x', 'y'],
          },
          description: '可选：多段折线/曲线拖拽路径点数组（至少 2 个点）。',
        },
        key: { type: 'string', description: '可选：拖拽时按住的修饰键（如 "alt" 复制拖拽、"shift" 约束方向）。' },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_scroll',
    description:
      '在指定元素或坐标位置平滑滚动滚轮/触控板（up / down / left / right）。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '可选：目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可选：在该元素位置滚动。' },
        x: { type: 'number', description: '可选：滚动位置 X。' },
        y: { type: 'number', description: '可选：滚动位置 Y。' },
        direction: {
          type: 'string',
          enum: ['up', 'down', 'left', 'right'],
          description: '滚动方向（down 为向下浏览内容，up 为向上返回顶部）。',
        },
        pages: {
          type: 'number',
          description: '滚动页数（默认 1，可传 0.5、2 等小数或整数）。',
        },
        pixels: {
          type: 'number',
          description: '可选：精确滚动像素距离（覆盖 pages）。',
        },
        key: { type: 'string', description: '可选：滚动时按住的修饰键。' },
      },
      required: ['direction'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_type_text',
    description:
      '向当前焦点或指定元素输入任意文本（原生支持中文、英文、符号与 Emoji），可选输入后自动按回车提交。长段多行文本或富文本建议优先用 computer_use_paste。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '可选：目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可选：先聚焦该输入框元素再输入。' },
        x: { type: 'number', description: '可选：先点击该坐标聚焦再输入。' },
        y: { type: 'number', description: '可选：先点击该坐标聚焦再输入。' },
        text: { type: 'string', description: '要输入的文本内容。' },
        submit: { type: 'boolean', description: '输入完成后是否自动按下 Return 回车键（默认 false）。' },
      },
      required: ['text'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_set_value',
    description:
      '直接替换指定可编辑输入框元素 (element_index) 的文本值（无障碍直写，若目标为 Electron/网页输入框会自动回退为全选粘贴且保留用户剪贴板）。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可编辑元素的编号。' },
        value: { type: 'string', description: '要设置的新文本值。' },
      },
      required: ['app', 'element_index', 'value'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_paste',
    description:
      '向目标应用粘贴多行文本、Markdown 或 HTML 富文本，并在粘贴完成后自动恢复用户原有的系统剪贴板内容（不污染剪贴板）。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '可选：目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可选：先聚焦该元素再粘贴。' },
        text: { type: 'string', description: '要粘贴的内容。' },
        format: {
          type: 'string',
          enum: ['text', 'md', 'html'],
          description: '内容格式：text（默认）、md、html。',
        },
      },
      required: ['text'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_press_key',
    description:
      '按下单个按键或组合快捷键（如 "Return"、"Escape"、"Tab"、"space"、"Up"、"Down"、"cmd+c"、"cmd+v"、"cmd+n"、"cmd+shift+f"、"cmd+space"）。',
    inputSchema: {
      type: 'object',
      properties: {
        app: {
          type: 'string',
          description: '可选：先激活目标应用再发送按键；省略则发送到当前全局焦点（如 Spotlight cmd+space）。',
        },
        key: {
          type: 'string',
          description: '按键或 + 连接的组合键（修饰键支持 cmd/super, ctrl, alt/opt, shift）。',
        },
        duration_ms: {
          type: 'number',
          description: '可选：按键保持毫秒数（默认 25）。',
        },
      },
      required: ['key'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_select_text',
    description:
      '在指定可编辑元素内查找并选中匹配的文本，或将光标置于匹配文本前/后。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '目标应用名或 Bundle ID。' },
        element_index: { type: 'number', description: '可编辑元素编号。' },
        text: { type: 'string', description: '要定位的文本内容。' },
        prefix: { type: 'string', description: '可选：紧邻的前置文本（用于区分重复词）。' },
        suffix: { type: 'string', description: '可选：紧邻的后置文本（用于区分重复词）。' },
        selection_type: {
          type: 'string',
          enum: ['text', 'cursor_before', 'cursor_after'],
          description: '选中文本本身（text，默认）、光标置于其前（cursor_before）或置于其后（cursor_after）。',
        },
      },
      required: ['app', 'element_index', 'text'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_perform_action',
    description:
      '触发元素的次要无障碍动作（如 ShowMenu、Increment、Decrement、Confirm、Cancel、Raise），或对应用执行 activate / hide / quit。',
    inputSchema: {
      type: 'object',
      properties: {
        app: { type: 'string', description: '目标应用名或 Bundle ID。' },
        element_index: {
          type: 'number',
          description: '可选：目标元素编号（省略时执行应用级动作 activate / hide / quit）。',
        },
        action: {
          type: 'string',
          description: '动作名称（如 "ShowMenu"、"AXRaise"、"activate"、"hide"、"quit"）。',
        },
      },
      required: ['app', 'action'],
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_start_recording',
    description:
      '开始录制全屏操作视频（硬件 H.264 MP4，最高 120fps，包含原生鼠标、科幻流光轨迹与实时小窗），用于演示/宣传。完成后调用 computer_use_stop_recording 获取视频路径。',
    inputSchema: {
      type: 'object',
      properties: {
        fps: { type: 'number', description: '帧率 30-120（默认 120）。' },
        include_stage: { type: 'boolean', description: '是否把右下角实时小窗也录进去（默认 true）。' },
      },
      additionalProperties: false,
    },
  },
  {
    name: 'computer_use_stop_recording',
    description: '停止录制并返回 MP4 视频文件路径、时长与大小。',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    name: 'computer_use_finish',
    description:
      '结束本轮电脑操控并立即收起屏幕底部的「Antigravity 正在操控」悬浮提示条。建议在完成桌面任务回复用户前调用。',
    inputSchema: {
      type: 'object',
      properties: {},
      additionalProperties: false,
    },
  },
];

const TOOL_TO_RPC = {
  computer_use_status: 'status',
  computer_use_list_apps: 'list_apps',
  computer_use_get_app_state: 'get_app_state',
  computer_use_get_desktop_state: 'get_desktop_state',
  computer_use_click: 'click',
  computer_use_move: 'move',
  computer_use_drag: 'drag',
  computer_use_scroll: 'scroll',
  computer_use_type_text: 'type_text',
  computer_use_set_value: 'set_value',
  computer_use_paste: 'paste',
  computer_use_press_key: 'press_key',
  computer_use_select_text: 'select_text',
  computer_use_perform_action: 'perform_action',
  computer_use_finish: 'finish',
  computer_use_start_recording: 'start_recording',
  computer_use_stop_recording: 'stop_recording',
};

async function handleToolCall(name, args = {}) {
  const rpcMethod = TOOL_TO_RPC[name];
  if (!rpcMethod) {
    throw Object.assign(new Error(`Unknown tool: ${name}`), { code: -32601 });
  }

  const res = await callDaemon(rpcMethod, args || {});
  const content = [{ type: 'text', text: JSON.stringify(res, null, 2) }];

  const wantInline = args?.inline_image !== false;
  const shotPath = res?.screenshot?.path;
  if (
    wantInline &&
    shotPath &&
    (name === 'computer_use_get_app_state' || name === 'computer_use_get_desktop_state') &&
    fs.existsSync(shotPath)
  ) {
    try {
      const b64 = fs.readFileSync(shotPath).toString('base64');
      content.push({
        type: 'image',
        data: b64,
        mimeType: 'image/png',
      });
    } catch {
      // keep text output with screenshot.path fallback
    }
    pruneOldScreenshots(40);
  }

  return {
    content,
    isError: res?.ok === false,
  };
}

function sendMessage(msg) {
  process.stdout.write(JSON.stringify(msg) + '\n');
}

async function handleRequest(req) {
  const { id, method, params } = req || {};
  if (id === undefined || id === null) {
    return;
  }
  try {
    if (method === 'initialize') {
      sendMessage({
        jsonrpc: '2.0',
        id,
        result: {
          protocolVersion: params?.protocolVersion || '2024-11-05',
          capabilities: { tools: {} },
          serverInfo: SERVER_INFO,
        },
      });
      return;
    }
    if (method === 'ping') {
      sendMessage({ jsonrpc: '2.0', id, result: {} });
      return;
    }
    if (method === 'tools/list') {
      sendMessage({ jsonrpc: '2.0', id, result: { tools: TOOLS } });
      return;
    }
    if (method === 'tools/call') {
      const result = await handleToolCall(params?.name, params?.arguments);
      sendMessage({ jsonrpc: '2.0', id, result });
      return;
    }
    sendMessage({
      jsonrpc: '2.0',
      id,
      error: { code: -32601, message: `Method not found: ${method}` },
    });
  } catch (err) {
    sendMessage({
      jsonrpc: '2.0',
      id,
      error: {
        code: typeof err?.code === 'number' ? err.code : -32603,
        message: err?.message || String(err),
      },
    });
  }
}

// Direct CLI mode: node computer-use-mcp.mjs --cli <rpcMethod> '<jsonParams>'
const cliIdx = process.argv.indexOf('--cli');
if (cliIdx !== -1) {
  const method = process.argv[cliIdx + 1] || 'status';
  const rawParams = process.argv[cliIdx + 2] || '{}';
  (async () => {
    try {
      const parsed = JSON.parse(rawParams);
      const out = await callDaemon(method, parsed);
      console.log(JSON.stringify(out, null, 2));
      process.exit(out?.ok === false ? 1 : 0);
    } catch (err) {
      console.error(JSON.stringify({ ok: false, error: err.message }, null, 2));
      process.exit(1);
    }
  })();
} else {
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  rl.on('line', (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    try {
      const req = JSON.parse(trimmed);
      void handleRequest(req);
    } catch (err) {
      process.stderr.write(`[computer-use-mcp] Invalid JSON: ${err.message}\n`);
    }
  });
}
