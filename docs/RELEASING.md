# 发布流程（手工）

当前仓库未自动打包。发布新版本：

```powershell
# 1. 从仓库目录打 zip（排除 .git）
$out = "zed-keil-kit-v1.3.zip"
Compress-Archive -Path .\* -DestinationPath $out -Force

# 2. 建 tag 并发布
git tag v1.3
git push origin v1.3
gh release create v1.3 $out --title "v1.3" --notes "变更说明"
```

> 想改成 GitHub Actions 自动打包：给 `gh` 增加 `workflow` 权限
> （`gh auth refresh -s workflow`），再添加 `.github/workflows/release.yml`。
