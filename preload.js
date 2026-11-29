const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('nova', {
  getKey: () => ipcRenderer.invoke('key:get'),
  setKey: key => ipcRenderer.invoke('key:set', key),
  send: payload => ipcRenderer.invoke('chat:send', payload),
  codex: payload => ipcRenderer.invoke('chat:codex', payload),
  onCodexProgress: callback => {
    const handler = (_event, data) => callback(data);
    ipcRenderer.on('codex:progress', handler);
    return () => ipcRenderer.removeListener('codex:progress', handler);
  },
  saveFile: data => ipcRenderer.invoke('file:save', data),
  copyText: value => ipcRenderer.invoke('clipboard:write', value),
  openExternal: url => ipcRenderer.invoke('external:open', url)
});
