CADPeta — 互換CAD（ARES / IJCAD / BricsCAD）版
===============================================

CADPeta は AutoCAD 互換の CAD でも動きます（PETAのPDF印刷経路とPETADATAの構造SVG書き出しの両方に対応します）。
本 zip には3製品ぶんのプラグイン DLL と、自動読込を登録するスクリプトを同梱しています。

  ares\2020\ … ARES Standard・ARES Commander 2020 用（.NET Framework 4.8 版）
  ares\2022\ … ARES Standard・ARES Commander 2022 用（.NET Framework 4.8 版）
  ares\2023\ … ARES Standard・ARES Commander 2023 用（.NET Framework 4.8 版）
  ares\2024\ … ARES Standard・ARES Commander 2024 用（.NET Framework 4.8 版）
  ares\2025\ … ARES Standard・ARES Commander 2025 用（.NET Framework 4.8 版）
  ares\2026\ … ARES Standard・ARES Commander 2026 用（.NET Framework 4.8 版）
  ares\2027\ … ARES Standard・ARES Commander 2027 用（.NET 8 版）
  ijcad\     … IJCAD 用（.NET 8）
  bricscad\  … BricsCAD 用（.NET 8）
  install.bat / uninstall.bat  … 自動読込の登録／解除（ダブルクリックで実行）
  register.ps1 / unregister.ps1  … 上記の本体（PowerShellから直接実行する場合のみ使用）
  compat_common.ps1  … register.ps1 と unregister.ps1 が読み込む共通の定義（単独では実行しない）
  compat_products.ps1  … インストーラーが参照する配布物の構成
  README-compat.txt（本ファイル）
  WATANABE_Kazufumi.cer / README-signing.txt … 発行元の信頼登録用（下記参照）


■ スクリプトの署名について（実行ポリシーが厳しい環境では先に登録）
  セットアップ用の .ps1 と各プラグイン DLL は配布元のコード署名証明書で署名しています。
  install.bat はプロセス限定の実行許可でregister.ps1を起動するため、通常の環境では
  実行ポリシーの個人設定に関係なく動作します。
  組織がグループポリシーで実行ポリシー（AllSigned等）を強制している環境では、
  先に同梱の WATANABE_Kazufumi.cer を信頼登録しないと register.ps1 が実行できません。
  手順は README-signing.txt を参照してください（管理者権限は不要）。

  コード署名は、PowerShell自体をAppLocker、WDAC、組織ポリシーなどで禁止している環境では実行許可になりません。
  PowerShellの使用が完全に禁止されている場合はinstall.batを実行せず、本書の「登録なしで使う」に従ってCAD内から手動で読み込んでください。
  起動時の常駐が必要な場合は、システム管理者へ各製品のDemandLoad登録を依頼してください。


■ 自動読込を登録する
  zipを展開し、install.batをダブルクリックしてください（AutoCAD版のinstall.batと同じ操作です）。
  開いた窓は、成功でも失敗でもキーを押すまで閉じません。
  表示された番号からARES、IJCAD、BricsCADのいずれかを選びます。
  選んだ製品が複数の版でインストールされている場合は、対応している版へまとめて登録します。
  ARESは、StandardとCommanderの両方を調べ、ares\<版>\ のDLLを使って登録します。
  このzipに対応するDLLが無い版を検出した場合は、製品名と年式を [WARNING] で知らせます。
  ARESの場合、プラグイン一式は登録時に、ARESが既定で信頼するユーザー領域
  %AppData%\ARES Standard Edition x64\CADPeta\<版>\（ARES Commanderは
  %AppData%\ARES Commander Edition x64\CADPeta\<版>\）へコピーしてから登録します。
  この場所はARESの信頼フォルダのため、読み込み時のセキュリティ確認（信頼できるフォルダにありません）が
  出ず、管理者権限も要りません。zipはどこへ展開しても構いません（Downloads等でも可）。
  インストール済みの版へもう一度実行すると、<版>フォルダの内容をzipの内容に置き換えます
  （前の版にだけあったファイルは残りません）。ARESが起動しているときは、
  何も変更せずに終了します。ARESを終了してから、もう一度実行してください。
  ARESは、一度起動してから終了するとプロファイルを作ります。インストールしてから一度も起動していない
  ARESには登録できないので、ほかのARESにだけ登録し、[WARNING]で知らせます。そのARESを一度起動して終了してから、
  もう一度実行してください。登録できるARESが1つも無いときは、何も変更せずに終了します。

  [DONE]と登録件数が表示されたら、登録の書込みと読み戻し確認は成功です。
  続けて、表示された対象CADをいったん終了してから起動し、コマンド行にPETAと入力してください
  （ARESは開始ページではなく、図面を開いたときにCADPetaを読み込みます）。
  PETAコマンドが開始した時点で、CAD上の自動読込確認まで完了します。
  [FAILED]と表示された場合は、直後の理由と「登録できない場合」を確認してください。

  PowerShellから実行する場合は、展開先で次のいずれかを実行します。

    powershell -File register.ps1 -Product bricscad
    powershell -File register.ps1 -Product ijcad
    powershell -File register.ps1 -Product ares

  -Productを省略すると、ダブルクリック実行と同じ製品選択を表示します。
  ARESの1版だけへ登録する場合は、-AresYear にこのzipの ares\<版>\ にある年式を指定します。
  -AresYearを指定すると、その版のARES StandardとARES Commanderの両方へ登録します。

■ 解除する
  uninstall.batをダブルクリックし、解除する製品を選んでください。
  ARESは、このzipが対応する年式のCADPetaの登録を解除します。
  IJCADとBricsCADは、選んだ製品で検出したすべての版のCADPetaの登録を解除します。

    powershell -File unregister.ps1 -Product bricscad
    powershell -File unregister.ps1 -Product ijcad
    powershell -File unregister.ps1 -Product ares

  install.bat が作ったものだけを削除します（他の設定には触れません）。詳しくは次節を参照してください。
  ARESの<版>フォルダは、中に置いたファイルも含めてフォルダごと削除します。インストールやアンインストールが
  途中で止まったときに残る<版>.newと<版>.oldのフォルダも、同じように削除します。
  ARESが起動しているときは、何も変更せずに終了します。


■ 登録の内容と手動での解除（uninstall.batが使えないときの逃げ道）
  install.bat（register.ps1）がARESに対して行うことは次の2つです。どちらもユーザー領域
  （%AppData%）だけで、管理者権限は要らず、レジストリにも書き込みません（1.1.0までの登録が残っていれば削除します。下を参照）。手動で消したいときはここを消せば元に戻ります。
  下の <製品> は Standard か Commander です。

  (1) プラグイン一式のコピー
      zip内の ares\<版>\ 一式を、ARESが既定で信頼するユーザーフォルダへコピーします。
        %AppData%\ARES <製品> Edition x64\CADPeta\<版>\
      この場所はARESの信頼フォルダなので、読み込み時のセキュリティ確認（信頼できるフォルダに
      ありません）が出ません。手動解除：このフォルダを削除します。

  (2) 起動時に自動で読み込ませる登録
      ARESのOPTIONSダイアログのAdd-Ins（起動時に読み込むファイルの一覧）に、上記コピー先のDLLを
      読み込むローダLISPを一覧の最後に登録します。ARESは図面を開くたびにこのLISPを実行します。
      ARES 2023以降のローダは、ほかのアドインの読み込みを止めないよう、読み込みを起動の処理の後に予約します。
      ARES 2020のローダはその場でDLLを読み込むので、一覧でCADPetaより後に並ぶアドインは読み込まれません。
      CADPetaのインストールの後に追加したアドインは、Add-Insでload_cadpeta.lspより上へ移してください。
      ARES 2020と2023では、一覧にほかのアドインがあり、そのアドインがコマンドを実行するLISPだと、CADPetaが読み込まれないことがあります
      （ARES 2023では、そのアドインが一覧でCADPetaの前にあっても後にあっても起きます）。そのときは「登録なしで使う」の手順で読み込んでください。
          - ローダ: %AppData%\ARES <製品> Edition x64\CADPeta\<版>\load_cadpeta.lsp
          - 登録先: %AppData%\ARES <製品> Edition x64\<内部版番号>\Profiles\<プロファイル>\profile.xml
                    の applications グループへ、name="load_cadpeta.lsp" の item を1つ追加します。
          手動解除：ARESのOPTIONS＞Add-Ins（またはAPPLOADの一覧）から load_cadpeta.lsp を外すか、
                    ARESを終了してから上記profile.xmlの当該itemブロックを削除します。加えて(1)のフォルダを削除します。

  CADPeta 1.1.0までのinstall.batは、ARES Standard 2024・2027をレジストリ
  （HKCU\SOFTWARE\Graebert GmbH\ARES Standard <版>\Applications\CADPeta）に登録していました。
  今のinstall.batは、Add-Insに登録できた版のこの登録を削除します。一度も起動していないため登録できなかった版の登録は、
  その版が今もこの登録でCADPetaを読み込むので残し、起動してからもう一度インストールしたときに置き換えます。
  uninstall.batは、この登録が残っていれば削除します。
  1.1.0で-DllPathを指定してインストールした場合は、DLLと同じフォルダにload_cadpeta.lspが残ります。
  今のinstall.batとuninstall.batはAdd-Insの項目だけを置き換え・削除するので、不要ならこのファイルを削除してください。

  IJCAD／BricsCADは各製品のApplicationsレジストリキー（HKCU）だけを使います。手動解除はそのCADPetaキーの削除です。


■ 登録できない場合
  [FAILED]と表示された場合は、その直後の理由（英語）を確認してください。
  「登録先が見つかりません」「プロファイルが見つかりません」の場合は、対象CADを一度起動して終了し、install.batを再実行します。
  ARESが起動しているという理由の場合は、ARESを終了してからinstall.batを再実行します。
  「対象DLLがありません」の場合は、zip内のファイルを個別に移動せず、zipを展開したフォルダーで実行します。
  [DONE]後もPETAが不明なコマンドになる場合は、次節の手動読込で同じ版のDLLを指定してください。
  手動読込でエラーが表示された場合は、そのメッセージとinstall.batが表示した対象、DLL、登録先を添えて報告してください。


■ 登録なしで使う（NETLOAD＝確実な逃げ道・管理者権限不要）
  自動読込を登録せず、その場かぎりでプラグインを読み込む方法です。製品ごとに
  読込コマンドが異なります（実測）。DLL は各 product フォルダの
  CadPeta.Plugin.<製品>.dll です。

  - BricsCAD : コマンド行で NETLOAD と入力し、bricscad\CadPeta.Plugin.Bricscad.dll を選ぶ
  - IJCAD    : コマンド行で  NETLOAD    と入力し、ijcad\CadPeta.Plugin.Ijcad.dll を選ぶ
               （IJCAD に -NETLOAD は無い。素の NETLOAD がファイル選択ダイアログを出す）
  - ARES     : コマンド行で  LoadDotNetApplication  を実行し、所有する版のフォルダの
               ares\<版>\CadPeta.Plugin.Ares.dll を指定します。
               install.bat を使った後なら、%AppData%\ARES <製品> Edition x64\CADPeta\<版>\ の
               DLL を指定すると、信頼できるフォルダの確認が出ません

  読み込めたら PETA / PETADATA が使えます。NETLOAD はその製品を閉じると解除されます。

  - PETA     : 指定した範囲を、印刷（プロット）したとおりの見た目のベクタ図にします。
               [Enter] で現在空間の全体、2点の指定でその窓の切り出しです。
               オプション O（オブジェクト）で出力対象を選んだ図形だけに絞り込めます。
               EMF をクリップボードへ載せます（Office で Ctrl+V）。
  - PETAOPT  : PETA が出力するファイルの形式（PDF・SVG・EMF・PNG）、出力先、
               ファイル名を設定します。既定では EMF だけを、図面のフォルダの下の
               CADPeta フォルダへ出力します。
  - PETADATA : CTB/STB を通さず、TrueColor、線種、文字、レイヤを保ったままの SVG を
               保存します。Inkscape 等で編集し直したいときに使います。


■ 製品別の注記
  - IJCAD の自動読込は検出したすべての版へ登録します。ユーザー単位（HKCU）へ登録できる環境では管理者権限は不要です。うまく常駐しない
    場合は、上記 NETLOAD か、IJCAD の APPLOAD ダイアログの「スタートアップに登録」
    （プロファイルに保存）を使ってください。
  - ARES Standard と ARES Commander は版でホストランタイムが異なります。
    CADPetaの2026以前向けには .NET Framework 4.8、2027向けには .NET 8 が必要です。
    自動読込はユーザー単位の
    プロファイル（%AppData%）へ登録します（管理者権限不要。レジストリへ書き込めない環境でも登録できます）。
    うまく常駐しない場合は NETLOAD（LoadDotNetApplication）を使ってください。
  - BricsCAD は検出したすべての版と言語キーへ登録します。既定でセキュリティ制限（SECURELOAD）が緩く、HKCU への登録で常駐できます。


■ ライセンス
  本体は MIT ライセンスです（同梱の LICENSE を参照）。
  依存ライブラリの表示は THIRD-PARTY-NOTICES.txt にまとめています。
