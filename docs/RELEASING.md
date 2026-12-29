# 发布流程（手工）

当前仓库未自动打包。发布新版本：

```powershell
# 1. 从仓库目录打 zip（只打已跟踪文件，自动排除 .git / vendor 等）
$out = "..\zed-keil-kit-repo-v1.3.1.zip"
git archive --format=zip --output $out HEAD

# 2. 先推 main，再打 tag 发布
git push origin main
git tag -a v1.3.1 -m "v1.3.1"
git push origin v1.3.1
gh release create v1.3.1 $out --title "v1.3.1" --notes "变更说明"
```

> 想改成 GitHub Actions 自动打包：给 `gh` 增加 `workflow` 权限
> （`gh auth refresh -s workflow`），再添加 `.github/workflows/release.yml`。
