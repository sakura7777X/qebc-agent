//go:build windows

package wingui

import (
	"context"
	"errors"
	"path/filepath"
	"time"

	"filippo.io/age"
	"github.com/lxn/walk"
	d "github.com/lxn/walk/declarative"
	"qenc.local/public/internal/securefs"
	"qenc.local/public/internal/threshold"
)

func message(e error) string {
	if e == nil {
		return "完成"
	}
	if errors.Is(e, context.Canceled) {
		return "已取消"
	}
	switch {
	case errors.Is(e, threshold.ErrKey):
		return "Invalid key file."
	case errors.Is(e, threshold.ErrDecrypt):
		return "Decryption failed."
	case errors.Is(e, threshold.ErrFormat):
		return "Invalid encrypted file."
	case errors.Is(e, securefs.ErrPermissions):
		return "无法验证受保护的文件权限。请选择支持 ACL 的本地目录（如 NTFS）。"
	case errors.Is(e, securefs.ErrExists):
		return "目标文件已存在。"
	}
	return "文件操作失败，请检查目录、权限和可用空间。"
}
func Run(keygen bool) error {
	var mw *walk.MainWindow
	var input, folder *walk.LineEdit
	var list *walk.ListBox
	var status *walk.TextEdit
	var progress *walk.ProgressBar
	var chooseInput, chooseKeys, removeKey, chooseFolder, start, cancel *walk.PushButton
	var paths []string
	busy := false
	closeAfter := false
	var stop context.CancelFunc
	setStatus := func(s string) {
		if status != nil {
			_ = status.SetText(s)
		}
	}
	pickFolder := func() {
		dlg := walk.FileDialog{Title: "选择保存目录"}
		ok, e := dlg.ShowBrowseFolder(mw)
		if e != nil {
			setStatus(message(e))
			return
		}
		if ok {
			_ = folder.SetText(dlg.FilePath)
		}
	}
	updateList := func() {
		names := make([]string, len(paths))
		for n, p := range paths {
			names[n] = filepath.Base(p)
		}
		_ = list.SetModel(names)
	}
	setBusy := func(b bool) {
		busy = b
		start.SetEnabled(!b)
		chooseFolder.SetEnabled(!b)
		cancel.SetEnabled(b)
		if !keygen {
			chooseInput.SetEnabled(!b)
			chooseKeys.SetEnabled(!b)
			removeKey.SetEnabled(!b)
		}
	}
	launch := func() {
		if busy {
			return
		}
		dest := folder.Text()
		if dest == "" {
			setStatus("请选择保存目录。")
			return
		}
		source := ""
		selected := append([]string(nil), paths...)
		if !keygen {
			source = input.Text()
			if source == "" || len(selected) < 2 {
				setStatus("请选择密文和至少两把不同私钥。")
				return
			}
		}
		ctx, cancelOp := context.WithCancel(context.Background())
		stop = cancelOp
		setBusy(true)
		progress.SetValue(0)
		setStatus("处理中…")
		go func() {
			var result string
			var fingerprint string
			var e error
			if keygen {
				result, e = threshold.GenerateFiles(ctx, dest)
				if e == nil {
					b, err := securefs.ReadFile(filepath.Join(result, "public.qpub"), threshold.MaxPublic)
					if err == nil {
						if p, err := threshold.ParsePublic(b); err == nil {
							fingerprint = p.Fingerprint()
						}
					}
				}
			} else {
				keys := make([]*age.HybridIdentity, 0, len(selected))
				for _, p := range selected {
					var b []byte
					b, e = securefs.ReadFile(p, threshold.MaxPrivate)
					if e != nil {
						break
					}
					var key *age.HybridIdentity
					key, e = threshold.ParsePrivate(b)
					clear(b)
					if e != nil {
						break
					}
					keys = append(keys, key)
				}
				if e == nil {
					result = filepath.Join(dest, threshold.DecryptedName(source))
					last := time.Time{}
					e = threshold.DecryptFile(ctx, source, result, keys, func(done, total int64) {
						if total <= 0 || time.Since(last) < 100*time.Millisecond {
							return
						}
						last = time.Now()
						v := int(float64(done) * 100 / float64(total))
						if v > 99 {
							v = 99
						}
						mw.Synchronize(func() { progress.SetValue(v) })
					})
				}
			}
			cancelOp()
			mw.Synchronize(func() {
				setBusy(false)
				stop = nil
				if e == nil {
					progress.SetValue(100)
					text := "完成\r\n" + result
					if fingerprint != "" {
						text += "\r\n公钥组指纹：\r\n" + fingerprint
					}
					setStatus(text)
				} else {
					setStatus(message(e))
				}
				if closeAfter {
					mw.Close()
				}
			})
		}()
	}
	height := 680
	title := "QENC 私钥解密"
	if keygen {
		title = "QENC 密钥生成器"
		height = 420
	}
	children := []d.Widget{}
	if !keygen {
		children = append(children,
			d.Label{Text: "加密文件"}, d.LineEdit{AssignTo: &input, ReadOnly: true},
			d.PushButton{AssignTo: &chooseInput, Text: "选择密文", OnClicked: func() {
				dlg := walk.FileDialog{Title: "选择密文", Filter: "QENC 文件 (*.qage)|*.qage|所有文件 (*.*)|*.*"}
				ok, e := dlg.ShowOpen(mw)
				if e != nil {
					setStatus(message(e))
				}
				if ok {
					_ = input.SetText(dlg.FilePath)
				}
			}},
			d.Label{Text: "私钥（任选两把，最多三把）"}, d.ListBox{AssignTo: &list, MinSize: d.Size{Width: 420, Height: 90}},
			d.Composite{Layout: d.HBox{}, Children: []d.Widget{
				d.PushButton{AssignTo: &chooseKeys, Text: "添加私钥", OnClicked: func() {
					dlg := walk.FileDialog{Title: "选择私钥", Filter: "QENC 私钥 (*.qkey)|*.qkey|所有文件 (*.*)|*.*"}
					ok, e := dlg.ShowOpenMultiple(mw)
					if e != nil {
						setStatus(message(e))
						return
					}
					if !ok {
						return
					}
					if len(paths)+len(dlg.FilePaths) > 3 {
						setStatus("最多加载三把私钥。")
						return
					}
					paths = append(paths, dlg.FilePaths...)
					updateList()
				}},
				d.PushButton{AssignTo: &removeKey, Text: "移除所选", OnClicked: func() {
					i := list.CurrentIndex()
					if i >= 0 && i < len(paths) {
						paths = append(paths[:i], paths[i+1:]...)
						updateList()
					}
				}},
			}},
		)
	} else {
		children = append(children, d.Label{Text: "生成一个公钥文件和三份私钥。任意两份私钥可以解密。"})
	}
	children = append(children, d.Label{Text: "保存目录"}, d.LineEdit{AssignTo: &folder, ReadOnly: true}, d.PushButton{AssignTo: &chooseFolder, Text: "选择目录", OnClicked: pickFolder},
		d.ProgressBar{AssignTo: &progress, MinValue: 0, MaxValue: 100},
		d.Composite{Layout: d.HBox{}, Children: []d.Widget{d.PushButton{AssignTo: &start, Text: map[bool]string{true: "生成密钥", false: "解密"}[keygen], OnClicked: launch}, d.PushButton{AssignTo: &cancel, Text: "取消", Enabled: false, OnClicked: func() {
			if stop != nil {
				stop()
				setStatus("正在取消…")
			}
		}}}},
		d.TextEdit{AssignTo: &status, ReadOnly: true, VScroll: true, Text: "", MinSize: d.Size{Width: 420, Height: 100}},
	)
	if e := (d.MainWindow{AssignTo: &mw, Title: title, MinSize: d.Size{Width: 540, Height: 360}, Size: d.Size{Width: 640, Height: height}, Font: d.Font{Family: "Microsoft YaHei UI", PointSize: 9}, Layout: d.VBox{MarginsZero: false}, Children: children}).Create(); e != nil {
		return e
	}
	mw.Closing().Attach(func(canceled *bool, _ walk.CloseReason) {
		if busy {
			*canceled = true
			closeAfter = true
			if stop != nil {
				stop()
			}
			setStatus("正在取消并清理临时文件…")
		}
	})
	mw.Run()
	return nil
}
