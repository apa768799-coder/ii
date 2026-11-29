const { app, BrowserWindow, ipcMain, dialog, clipboard, shell } = require('electron');
const path = require('path');

let win;

function createWindow() {
  win = new BrowserWindow({
    width: 1440,
    height: 940,
    minWidth: 900,
    minHeight: 650,
    backgroundColor: '#f6f9f7',
    title: 'NOVA AI',
    icon: path.join(__dirname, 'nova-icon.ico'),
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false
    }
  });
  win.loadFile('index.html');
}

app.whenReady().then(() => {
  createWindow();
  app.on('activate', () => {
    if (!BrowserWindow.getAllWindows().length) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});

// The renderer never receives or stores the APInex provider secret.
ipcMain.handle('clipboard:write', (_, value) => {
  clipboard.writeText(String(value ?? ''));
  return true;
});

ipcMain.handle('external:open', async (_, url) => {
  const parsed = new URL(String(url));
  if (parsed.protocol !== 'https:' || !['apinex.bond', 'supabase.com'].includes(parsed.hostname)) {
    throw new Error('Недопустимый внешний адрес.');
  }
  await shell.openExternal(parsed.toString());
  return true;
});

ipcMain.handle('file:save', async (_, { name, content }) => {
  const result = await dialog.showSaveDialog(win, {
    defaultPath: name || 'nova-output.txt'
  });
  if (result.canceled || !result.filePath) return false;
  const fs = require('fs');
  fs.writeFileSync(result.filePath, String(content ?? ''), 'utf8');
  return true;
});
