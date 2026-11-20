# Инвентарь для справки Sputnik Notebook

Сверка: **13 ноября 2026 года**. Дополнение к [проекту справки](notebook-help-design.md).

Это инвентарь текущего кода и контрактов для подготовки материалов. Он фиксирует интерфейс, действия и необходимые примеры; runtime/UI-проверки приложения в рамках этой сверки не повторялись. Названия будущих статей и example-книг ниже — план.

## 1. Изменения относительно раннего плана

| Область | Что требуется учесть |
| --- | --- |
| Палитра | **35 инструментов, 33 сохраняемых kind**. Config Editor сохраняется как Input; Image Annotator — как Image. Оба получают отдельную статью и собственную example-книгу. |
| Компоненты ячейки | **8 инструментов, 7 kind**: добавлены Config Editor и Audio Player; Config Editor использует kind Input. |
| Категории | Layout / Controls / Display / **Annotations** / Services. Image Annotator и Audio Annotator находятся в Annotations. |
| Межлистовые данные | Exports в ячейке и Imports на листе, схема проекта 5, передача снимков значений, Watch/Manual и контролируемые итерации циклов. |
| Remote Servers | Settings → Servers, отдельный выбор Execution, Sync/Projects/Download, reconnect, конфликты, серверные запуски и сервисы. Save Server только сохраняет профиль. |
| Remote actions и история | Адресные Stop/Force Stop/Restart для invocation, общая серверная история, paging, Pin/Rename/Delete и scoped Restore; нужны capabilities обновлённого Core. |
| Параметры | Config JSON/YAML/TOML; Range как единое значение, Inclusive/Exclusive, Step, варианты слайдеров; отдельный Project Inputs manager. |
| Зависимости | Registry, версии/сборки, общая установка и точные ссылки книги, короткие импорты, отдельные согласия установки и исполнения. |
| Python/Ruby | Dependency manifests, подготовка окружений, поколения, логи, retry и выбор worker environment. |
| Разрешения | Notebook Permissions и Worker Settings, каталог grants с поиском, targets, область книги/worker и выбранная машина. |
| Организация рабочего места | Notebook Library, переименование листа без смены ID, сворачивание sidebar, отдельное окно доски. |
| Настройки | Appearance / Resources / Servers; лимиты книги и app defaults, сведения о версии приложения/VM и сборке. |
| Web | Редактор документов и досок, выполнение, media, environments, история и все 33 kind; отдельные правила ACL, файлов, восстановления draft и Save. |

## 2. Компоненты

Источник идентичности и категорий — `NotebookComponentTool.all` / `componentKind`; доступность в ячейках — `NotebookCellUI.paletteKinds` / `supportedKinds` в [NotebookBoard.swift](../../tools/notebook-macos/NotebookBoard.swift). «Ячейка» означает авторский pre/post-компонент; автоматические result/progress/figure-представления учитываются отдельно.

Каждая строка требует **своей** книги `Samples/Components/<tool_id>.sputnikbook`. Ключ примера — `tool_id`, а `persisted_kind` хранится отдельно: объединение по kind потеряло бы две отдельные карточки и две книги.

| tool_id | Название в macOS | Категория | persisted_kind | Ячейка |
| --- | --- | --- | --- | --- |
| `tabs` | Tabs | Layout | `tabs` | — |
| `split` | Split View | Layout | `split` | — |
| `group` | Group / Accordion | Layout | `group` | — |
| `input` | Input | Controls | `input` | Да |
| `config_editor` | Config Editor | Controls | `input` | Да, preset |
| `parameter_form` | Parameter Form | Controls | `parameter_form` | Да |
| `parameter_presets` | Parameter Presets | Controls | `parameter_presets` | — |
| `range_input` | Range Input | Controls | `range_input` | —; Range также настраивается как Input |
| `date_input` | Date / Time Input | Controls | `date_input` | — |
| `audio_input` | Audio Input / Recorder | Controls | `audio_input` | — |
| `file_input` | File / Dataset Input | Controls | `file_input` | — |
| `action` | Action Button | Controls | `action` | — |
| `execution_controls` | Execution Controls | Controls | `execution_controls` | — |
| `rich_text` | Text Cell | Display | `rich_text` | —; текстовый блок листа — отдельная сущность |
| `text` | Text / Value | Display | `text` | — |
| `metric` | Metric / KPI | Display | `metric` | Да |
| `status` | Status / Alert | Display | `status` | — |
| `log` | Log Viewer | Display | `log` | — |
| `artifacts` | Artifact Browser | Display | `artifacts` | — |
| `result` | Result Inspector | Display | `result` | —; автоматический инспектор остаётся у ячейки |
| `table` | Data Table | Display | `table` | Да |
| `task_monitor` | Task Monitor | Display | `task_monitor` | — |
| `run_history` | Run History | Display | `run_history` | — |
| `experiment_compare` | Experiment Compare | Display | `experiment_compare` | — |
| `image_annotator` | Image Annotator | Annotations | `image` | Отдельного preset в cell palette нет |
| `audio_annotator` | Audio Annotator | Annotations | `audio_annotator` | — |
| `audio` | Audio Player | Display | `audio` | Да |
| `progress` | Progress | Display | `progress` | —; автоматический progress остаётся у ячейки |
| `stopwatch` | Stopwatch | Display | `stopwatch` | — |
| `plot` | Figure | Display | `plot` | —; автоматические Figure остаются у ячейки |
| `live_chart` | Live Chart | Display | `live_chart` | Да |
| `image` | Image | Display | `image` | Да |
| `image_carousel` | Image Carousel | Display | `image_carousel` | — |
| `run` | Run Button | Controls | `run` | — |
| `periodic_work` | Periodic Work | Services | `periodic_work` | — |

Multi-series — часть Live Chart; Config в Parameter Form — представление String-поля; Image/Carousel могут включать annotations без смены kind. Примеры вариантов остаются в книге соответствующего инструмента; отдельные Config Editor и Image Annotator из палитры имеют собственные книги дополнительно.

Web [boardTools](../../apps/notebook-web/frontend/src/board-editor.ts) содержит все **33 kind**. Config Editor и Image Annotator настраиваются через Input/Image. Наличие renderer не доказывает равенство всех операций и файловых прав с macOS.

## 3. Действия и точки входа

Первый столбец — предлагаемый стабильный ID группы действий для реестра справки. Одна группа может содержать несколько кнопок, поэтому её нельзя считать числом команд приложения. Для каждой конкретной команды при написании статьи фиксируются label, условия доступности, изменяемое состояние, сохранение и возможное выполнение.

### Приложение, библиотека и документ

| ID группы | Действия текущего интерфейса | Что объяснить |
| --- | --- | --- |
| `app.about` | About Sputnik Notebook; получение build identity | Версии приложения/языка, commit и dirty markers; идентичность сборки для диагностики |
| `app.settings` | Settings… → Appearance / Resources / Servers | Область хранения настроек и отличие от настроек книги |
| `app.lifecycle` | Close / Quit; Save All / Cancel / Discard Changes | Судьба черновиков, уже сохранённой структуры и серверных вычислений |
| `book.open` | New Notebook… / Open… | Создание/открытие `.sputnikbook`, совместимость схем, отсутствие Run при открытии |
| `book.save` | Save Current Tab / Save All Tabs | Сохраняемые данные, drafts, отдельный Apply и конфликт сохранения |
| `library.browse` | Развернуть библиотеку/проект; Last Opened / Date Created / Name | Сохранённый список, Missing, повторная доступность файла |
| `library.add` | Add from Folder… | Рекурсивное добавление без дублей и без открытия/исполнения книг |
| `library.path` | Copy Path / Show in Finder | Путь пакета и недоступный диск |
| `workspace.layout` | Show/Hide Sidebar; Open board in separate window / Return | Клавиатура, навигация и принадлежность отдельного окна той же книге |
| `sheet.create` | Sheets → +; создание с suggested ID и numbered title | Стабильная identity, первая ячейка, сохранение структуры без вычисления |
| `sheet.rename` | Карандаш заголовка / Rename Sheet… | Меняется display title; ID и привязки остаются; валидация имени |
| `module.edit` | Modules → +; редактирование/Save; Auto-import | Профиль модуля, влияние Apply, отдельное от межлистового export |
| `cell.structure` | Add Code Cell / Add Text Block; move up/down; Delete Cell | Порядок зависимостей, сохранение, Hard ID и привязки |
| `cell.edit` | Undo/Redo, Cut/Copy/Paste/Select All; свернуть/раскрыть source | Условия source collapse, несохранённый текст, Greek replacement |
| `cell.interface` | Components…; local parameters; pre/post; Save Components / Cancel | 8 инструментов, 7 kind, область параметров и сохранение defaults |
| `cell.identity` | Просмотреть/копировать/изменить Hard ID | Отличие от номера и обновление зависимых привязок |
| `cell.exports` | Exports → выбор нескольких bindings, aliases, Apply / Cancel | Редактирование `export … as …` в исходнике; публикация после успешного Run |
| `sheet.imports` | Imports → выбрать export, Add, local name, Remove, Save / Cancel | Настройка связей между листами, read-only binding, отсутствие вычисления при Save |

Источники: [меню](../../tools/notebook-macos/NotebookApp.swift), [листы](../../tools/notebook-macos/NotebookView.swift), [библиотека](../../tools/notebook-macos/NotebookWelcomeView.swift), [редакторы передач](../../tools/notebook-macos/NotebookTransferEditors.swift), [окно доски](../../tools/notebook-macos/NotebookBoardView.swift).

### Выполнение, параметры и доски

| ID группы | Действия | Что объяснить |
| --- | --- | --- |
| `execution.run` | Run Selected Cell / Run All Cells / Run Module | Источник, выбранный host, подготовка, доступность Run и актуальность revision |
| `execution.environment` | Apply Saved Modules / Restart Worker | Публикация окружения, потеря heap и отсутствие replay; отличия local/remote |
| `execution.stop` | Stop / Force Stop | Cooperative cancellation, drain, подтверждение завершения worker и точный target |
| `execution.navigate` | Show Running Cell / Open Dependencies… из ошибки | Переход к источнику без повторного запуска |
| `execution.watch` | Manual ↔ Watch; явная следующая итерация цикла | Invalidation, stale Manual barrier, межлистовая волна и iteration-ready |
| `inputs.definitions` | Project Inputs / Manage project inputs…; New Parameter / Delete | Сохранённые определения, типы/defaults и используемые привязки |
| `inputs.apply` | Apply / Return; Slider release; выбор значения; form Reset / Defaults | Draft, принятый snapshot, атомарность, Watch/Manual и равные значения |
| `config.edit` | Edit… / Import… / Export… / Format JSON / Reset / Cancel / Apply / Use Config | JSON/YAML/TOML, точный текст и staging в форме/default editor |
| `board.author` | New/Edit board; palette search/category; add/bind/move/duplicate/remove; Undo/Redo; Save Board / Cancel | Сетки, вложенные панели, layout и источник каждого компонента |
| `board.action` | Run Button / Action / Execution Controls | Sheet/cell/invocation targets; независимые состояния и адресные Stop/Restart |
| `service.lifecycle` | Start / Pause / Run Once / Stop / Clear history | Расписание агента, текущий вызов, остановка будущих вызовов и история сервиса |
| `media.use` | File choose/drop; image import/save/select; audio Record/Accept/Discard/Apply и playback | Клиентский файл, серверный ресурс и managed asset; сохранение выбранного кадра |
| `data.accept` | Apply/Clear selection; Annotate; Undo/Redo; Apply/Discard labels | Черновик, source hash, accepted data и границы поддержки конкретного клиента |
| `output.inspect` | Inspect/Pretty/Find; table sort/filter/export; plot axes/zoom/PNG; log filter/copy/save | Операции просмотра, bounded snapshots и stale/provenance |
| `history.manage` | Refresh/load more; Inspect; Pin/Rename/Delete/Export; Compare/CSV; Restore | Local history и server history, защищённые записи, scope/version и возможный Watch при remote Restore |

Для lifecycle и snapshot-операций сверяться с [моделью](../../tools/notebook-macos/NotebookModel.swift), [Execution Controls](../../tools/notebook-macos/NotebookExecutionControlsView.swift), [историей](../../tools/notebook-macos/NotebookRunHistoryView.swift) и [remote-исправлениями 2 ноября](../engineering/notebook-remote-actions-fixes-2026-11-02.md). Старый аудит 1 ноября не является текущей матрицей доступности.

## 4. Remote Servers

Remote Servers — самостоятельный раздел руководства и инвентаря действий. Это управление host/соединением, а не новый kind палитры. Профиль сервера, привязка книги, revision, worker epoch, принятый Run и schedule имеют разные сроки жизни.

### Профили и подключение

| ID группы | UI / поля | Обязательная тема справки |
| --- | --- | --- |
| `remote.profile` | Settings → Servers; Configuration / New server; Name | Создание/редактирование профиля; Save Server не переключает открытую книгу и не запускает Run |
| `remote.ssh` | Connection = SSH tunnel; SSH host / SSH port / Core port / State directory | Существующие SSH keys / known_hosts, loopback tunnel и получение credential |
| `remote.https` | Connection = Direct HTTPS; Server URL / Access token | Credential вне документа; пустое поле сохраняет существующий token |
| `remote.choose` | Иконка Server settings; Execution → This Mac / сохранённый сервер | Отдельный выбор host; неизвестный профиль, подключение и доступность Run |
| `remote.sync` | Sync; синхронизация drafts и явный Run | Полный snapshot, серверная revision, сохранение на диск и публикация на сервер как разные операции |
| `remote.projects` | Projects… / Server copies… → Download… | Копия с файлами и привязкой; reattach к существующим runtime |
| `remote.reconnect` | Disconnect / Reconnect / Reconnect without resending | Disconnect не равен Stop; pending ticket, receipt и отсутствие автоматического повтора нового Run |
| `remote.conflict` | Publish local version…; скачать серверную копию | CAS, сохранённые drafts, явный выбор и возможный новый конфликт |
| `remote.workers` | Worker Settings / Notebook Permissions; Stop / Force Stop / Restart | Book/sheet/invocation scope, runtime epoch, потеря heap и адресные команды |
| `remote.capabilities` | Недоступная команда / требование обновить Core | `project_inputs`, `cell_inputs`, `board_actions`, `server_periodic`, `worker_grants`, `book_worker_grants`, `run_document`, `dependency_management`, `package_catalog`, `desktop_policy`, `targeted_restart`, `desktop_history` |

У текущего редактора профилей нет отдельной команды Delete Server. Не описывать её как существующую. Конкретные адреса лабораторных серверов и их credentials не входят в учебные книги.

### Сценарии, которые должен покрывать раздел

1. Настроить профиль, сохранить его, затем явно выбрать Execution и впервые запустить лист.
2. Различить Save, Sync и Run; изменить документ при просмотре прежнего результата.
3. Закрыть клиент во время серверного Run, открыть книгу снова и наблюдать тот же Run без replay.
4. Восстановить соединение при потерянном ответе; различить receipt recovery и новую команду.
5. Разрешить revision conflict, сохранив локальный draft и возможность получить серверную копию.
6. Применить project/cell inputs: атомарный snapshot, Watch и Manual, неинициализированный лист.
7. Выполнить две независимые Action и лист; остановить/перезапустить правильный target. Для включённого сервиса сначала Pause перед Restart.
8. Запустить серверный Periodic Work; объяснить, почему закрытие клиента/скрытие доски не Pause. После перезапуска агента требуется явный Start.
9. Просмотреть общую серверную историю с другого клиента, изменить metadata, восстановить один scope параметров с предварительным просмотром.
10. Передать значения между листами на сервере и увидеть provenance импортированного снимка; ошибка transfer не подменяется старым значением.

Источники: [панель и редактор](../../tools/notebook-macos/NotebookServerView.swift), [remote controller и negotiated capabilities](../../tools/notebook-macos/NotebookRemote.swift), [Settings tabs](../../tools/notebook-macos/NotebookPreferences.swift), [inputs/Watch/actions/services](../engineering/notebook-remote-inputs-watch-actions.md), [targeted lifecycle/history](../engineering/notebook-remote-actions-fixes-2026-11-02.md).

## 5. Межлистовые импорты и экспорты

### Что реализовано

- **Exports** открывается у code-ячейки. Анализатор предлагает bindings исходника, допускает несколько выбранных переменных и export aliases. Apply меняет декларации в source; вычисление и публикация значений требуют Run. Удалённый/изменённый binding требует исправления.
- Синтаксис: `export value as public_name`. Передаётся итоговое значение после тела ячейки. Ошибка вычисления или сериализации оставляет export недоступным для свежего импорта.
- **Imports** относится к листу: выбор source sheet / stable Cell ID / export, local name, Add/Remove, Save/Cancel. Настройки сохраняются в массиве `imports` схемы **5** с полями `name`, `sheet`, `cell`, `export`. Это не синтаксис `import` модулей.
- Импорт — read-only binding в code-ячейках принимающего листа. Runtime листов остаются отдельными; передаются снимки объектов, а не общий heap. Нельзя объяснять это как прямое обращение к переменной соседнего runtime.
- Сериализация сохраняет типы, ссылки и топологию поддержанных коллекций/экземпляров. Принимающему окружению нужен модуль класса. Для специальных объектов есть instance `sputnik_transfer_dump()` → Bytes и class `sputnik_transfer_load(bytes)` → instance. Совместимость payload обеспечивает пакет. Tensor-адаптер восстанавливает данные на CPU; file descriptors, sockets и running tasks не передаются.
- Изменение опубликованного источника использует правила Watch/Manual зависимых ячеек. Устаревший или отсутствующий поставщик не должен выглядеть как свежий импорт. Для листовых циклов автоматическая волна откладывает обратную связь уже исполненным ячейкам и предлагает следующую ручную итерацию; UI показывает cycle/iteration-ready.
- Лист с входящими ссылками нельзя удалить, пока связи не сняты. Переименование display title и перемещение ячейки не заменяют stable IDs.
- Текущий контракт: до 128 imports на лист, до 128 exports на ячейку и до 7 MiB encoded imports на лист через worker. В remote provenance сохраняются точные snapshot/digest, зафиксированные до dispatch на всё выполнение.

### Обязательные учебные сценарии

| Сценарий | Что должен увидеть пользователь |
| --- | --- |
| Producer → Consumer | Создать export через UI и код, связать Import под другим local name, выполнить producer и consumer |
| Несколько exports | Выбрать несколько bindings, задать aliases, объяснить конфликты и отсутствующий binding |
| Watch и Manual | Новая успешная публикация обновляет Watch; Manual требует Run; связь сохраняется при перемещении ячейки |
| Неудачная публикация | Ошибка кода/transfer, отсутствующий export и необходимость восстановить поставщика; старый результат помечен |
| Цепочка A → B → C | Порядок передачи снимков и влияние изменения первого источника |
| Цикл A ↔ B | Начальные данные, конечная автоматическая волна, iteration-ready и явная следующая итерация |
| Типы и изоляция | Коллекции и экземпляры, отсутствие общего heap; специальный adapter — дополнительный сценарий с явной зависимостью |
| Save/reopen/удаление | Сохраняется конфигурация связей; runtime-состояние требует выполнения; снять import перед удалением источника |
| Remote/provenance | Повторное соединение и история показывают использованный snapshot, а не текущее значение producer |

Предусмотреть отдельную сквозную книгу **Cross Sheet Data Flow.sputnikbook**; основные сценарии работают на встроенных типах без ML-пакета. Autoencoder Showcase служит дополнительным прикладным примером. Устройства/GPU и большие tensor payload не требуются для понимания механизма.

Источники: [формат и передача](../engineering/notebook-boards-v1.md), [Exports/Imports UI](../../tools/notebook-macos/NotebookTransferEditors.swift), [отображение cycle/iteration-ready](../../tools/notebook-macos/NotebookView.swift), [native bridge](../../packages/notebook-core/native/notebook.cpp), [server wave/provenance](../../packages/notebook-core/src/notebook/core.s), [release 0.3.0](../releases/0.3.0-8-macos.md). Проверки расположены в [worker host tests](../../tests/notebook_worker_host_tests.cpp), [macOS model tests](../../tests/notebook_macos_model_tests.swift), [remote tests](../../tests/notebook_remote_tests.s).

## 6. Зависимости, окружения и настройки

| ID группы | Действия / настройки | Существенное правило |
| --- | --- | --- |
| `dependencies.open` | Dependencies… в меню/toolbar/sidebar и Notebook Settings → Manage Dependencies… | Один редактор, выбранный local/remote host |
| `packages.registry` | Find Versions → Version → Build → Install Package | Latest stable/recommended build, точная identity, отдельные установленные варианты |
| `packages.source` | Choose Folder or .sputnikpkg… / server path; Install Local Package | Путь относится к выбранной машине; native/source/large согласия задаются явно |
| `packages.remove` | Remove / Unlink | Удаление ссылки книги сохраняет общую установку и исходную директорию; прямой remote unlink может быть недоступен |
| `packages.trust` | Allow native code / Build native code / large packages; Grant Native Execution… | Согласие установки и runtime `ffi.call`/`ffi.load`/`fs.read` — разные решения |
| `packages.imports` | Короткий registry import и `packages/imports.index` | Сохранённый alias, приоритет собственных модулей; Run не ищет пакет в сети |
| `environments.manifests` | Sputnik / Python / Ruby tabs; Add Line / Save Files / Reload Files / Discard | requirements.lock/txt, Gemfile/lock; конфликт внешних изменений |
| `environments.prepare` | Create Empty venv / Resolve Gemfile.lock / Save and Prepare Environment | Явная подготовка, поколения, лог, failure/retry, idle worker restart без replay |
| `permissions.book` | Notebook Permissions; каталог grants, поиск, target, Add/Remove/Clear и Apply | Разрешения книги и worker имеют разные scopes; grants не выдаются самим документом |
| `permissions.worker` | Worker Settings → Environment directory / grants / Apply and Restart Worker | Automatic/custom local/server path; выбранный worker и потеря runtime |
| `settings.appearance` | Light/Dark, цветовые схемы, Greek substitution | App preference, немедленное применение, правила редактора кода |
| `settings.resources` | Resources → Restore Defaults / Save App Defaults | Отдельные app defaults |
| `book.resources` | Resource Limits for This Notebook; Use App Defaults for All Fields / Save | Overrides книги и ограничения оператора; Restart не обнуляет бюджет |
| `book.results` | Keep results from the previous run | Авторская настройка в книге; snapshots в памяти |
| `book.media` | Manage unused media… → перемещение/восстановление | Локальная операция, не общий remote GC |

Восемь полей ресурсов: Saved runs, Keep history (days), History storage (MiB), One run snapshot (MiB), Keep disk space free (MiB), Server revisions, One run (seconds), Total run time per book (seconds). Для каждого указать наследование/единицы и effective policy; ограничения storage и computation не смешивать с RAM/GPU telemetry.

Источники: [Dependency UI](../../tools/notebook-macos/NotebookDependenciesView.swift), [foreign environments](../engineering/notebook-foreign-environments.md), [Worker/Notebook Permissions](../../tools/notebook-macos/NotebookWorkerSettingsView.swift), [настройки книги](../../tools/notebook-macos/NotebookBookSettingsView.swift), [поля resource policy](../../tools/notebook-macos/NotebookResourcePolicy.swift), [policy contract](../engineering/notebook-resource-policies.md), [изменения registry/коротких imports](../engineering/notebook-nine-fixes-2026-10-31.md).

## 7. Матрица клиентов и актуальности

| Возможность | macOS local | macOS remote | Web / Core |
| --- | --- | --- | --- |
| Project/cell inputs и Watch | Поддержаны | Поддержаны обновлённым Core; accepted state отдельно от defaults | Поддержаны через Core и ACL |
| Actions / Periodic Work | Локальные invocation/schedule | Серверные invocation/schedule; закрытие клиента не Pause | Серверные invocation/schedule |
| Targeted lifecycle | Цель выбранного controller/component | Нужен `targeted_restart`; Run/epoch и отдельные owners | Через Core; правила доступа клиента |
| История / Restore | Локальные snapshots; Restore без Run | Общая retained history при `desktop_history`; scoped input Restore может запустить Watch | Retained history/Compare/scoped Restore; без heap restore |
| Table selection / image annotations Apply | Поддержаны | В текущих macOS bindings заблокированы при `remote.isSelected` | Есть отдельный Core media acceptance / source protocol |
| File/media | Локальные файлы и managed resources | Доступность зависит от конкретного control и синхронизации | Managed upload; нет произвольного desktop/server filesystem authority |
| Artifact Browser | Поддерживает разрешённые локальные пути | Проверять доступность конкретного файла/представления | Только валидированные relative members immutable revision; не любые generated files |
| Result/Log/Status/Task Monitor | Native viewers | Remote presentation/capabilities | Есть все четыре renderer; bounded captured data, другой набор UI-операций |
| Межлистовой transfer | Схема 5 и Exports/Imports UI | Core поддерживает snapshots/provenance/waves | Core-механизм есть; отдельный browser authoring UI требует самостоятельной сверки |
| Раздельное окно доски / Library | Поддержаны | Native host UI остаётся тем же | Не переносить native window/Finder-команды в браузер |

Матрица не устанавливает полную feature parity: при написании карточки нужна проверка конкретной операции и capabilities. Устаревшие фразы из ранних документов об отсутствии remote project inputs/actions/history нельзя переносить в справку. Аудит web Stage 4i.1 уже дополнен Stage 4i.2: Status/Artifacts/Task Monitor теперь присутствуют.

У web есть собственные действия: GitHub sign-in/sign-out, owner/editor/viewer sharing, создание/дублирование/перемещение/удаление листов, файлы/модули и import/export книги, Review saved changes, трёхстороннее разрешение конфликтов, IndexedDB Restore/Delete draft, environments/worker grants, retained runs и временный preview. Это отдельные статьи/платформенные примечания; их наличие не добавляет соответствующие команды в macOS.

Анонимный public app lifecycle и внешняя production acceptance не считаются завершёнными на основании названия public policy или частного preview. Пользовательская справка описывает подтверждённые входы текущего клиента.

Источники: [web implementation, включая поздние этапы](../engineering/notebook-web-implementation.md), [web README](../../apps/notebook-web/README.md), [selection bindings macOS](../../tools/notebook-macos/NotebookSelection.swift), [shared core](../../packages/notebook-core/README.md).

## 8. Комплект примеров и дальнейшая работа

Обязательный минимум — **35 отдельных component example-книг**, по одной на каждый `tool_id` таблицы. Помимо них запланировать сквозные книги:

- **Cross Sheet Data Flow.sputnikbook** — сценарии раздела 5.
- **Remote Execution.sputnikbook** — выбор host, inputs, reconnect, actions/services, server history; сервер и credentials задаёт пользователь отдельно.
- **Dependencies.sputnikbook** — версия/сборка, import alias, установка/удаление ссылки и runtime grants.
- **Foreign Environments.sputnikbook** — маленькие Python/Ruby-сценарии как опциональная capability с явными prerequisites.
- **Resource Policies.sputnikbook** — наследование, ограниченный Run, исчерпание бюджета и доступность Stop.

Эти сквозные книги не заменяют ни одну component-книгу. Library, профиль сервера, About и app preferences дополняются инструкциями/checklist: профиль или credential не встраивается в `.sputnikbook` ради формального примера.

Следующий этап реализации справки должен превратить инвентарь в проверяемые реестры tool/kind/action/settings/API/examples, сверить все условные inspector-поля и linked-source anchors. Приложение и example-книги при текущей актуализации не создаются.
