# oneclick
基于noVNC的远程桌面一键部署

# 默认
- 当前设置的是开机自启动，每次开机后会自动启动一个远程桌面，监听端口是 6080，VNC 端口是 5900，密码是 123456
- 启动后浏览器访问 http://localhost:6080/vnc.html ，密码是 123456，即可远程连接到桌面

# 部署
- 双击运行 oneclick\deploy.cmd ，在弹出的 UAC 里点“是”，让它跑完（窗口会停住不再闪退）
跑完后他会添加到C:\Windows\System32\oneclick 目录下
- 双击运行 oneclick\start.cmd ，在弹出的 UAC 里点“是”，让它跑完（窗口会停住不再闪退）
跑完后他会在浏览器打开 http://localhost:6080/vnc.html ，密码是 123456

- 修改密码：
  - 编辑 oneclick\start.ps1 ，修改 $password 的值
  - 保存后，双击运行 oneclick\start.cmd ，在弹出的 UAC 里点“是”，让它跑完（窗口会停住不再闪退）