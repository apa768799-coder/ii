const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('nova', {
  saveFile: data => ipcRenderer.invoke('file:save', data),
  copyText: value => ipcRenderer.invoke('clipboard:write', value),
  openExternal: url => ipcRenderer.invoke('external:open', url)
});
