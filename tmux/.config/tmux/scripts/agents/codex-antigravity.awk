BEGIN {
    FS = OFS = "\t"
    provider["codex"] = "codex"
    provider["antigravity"] = "agy"
}
$1 == "pane" { pane[$4] = $2; title[$4] = $9 }
$1 == "process" && $4 in provider && $6 in pane {
    print pane[$6], provider[$4], title[$6], $2
    delete pane[$6]
}
