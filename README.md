# mcp-cfe-build

MCP-сервер для **сборки и выгрузки расширений 1С (.cfe)** через `ibcmd`.

Работает с Cursor / Claude и любым MCP-клиентом (stdio).  
Не ускоряет саму платформу — даёт агенту стабильные tools вместо ручных PowerShell-ритуалов.

Репозиторий: [github.com/shadkonstantin/mcp-cfe-build](https://github.com/shadkonstantin/mcp-cfe-build)

## Tools

| Tool | Назначение |
|---|---|
| `cfe_status` | Префлайт: пути, `.dev.env`, ibcmd, Designer lock, order |
| `cfe_list` | Список расширений в ИБ |
| `cfe_assert_order` | Порядок групп типов в `Configuration.xml` |
| `cfe_build` | Сборка `.cfe` из XML `src` (UUID-flow) |
| `cfe_dump` | Выгрузка расширения в папку |
| `cfe_load` | Загрузка `.cfe` в слот ИБ (`confirm=true` для protected) |

## Требования

- Windows + Node.js ≥ 18  
- Платформа 1С с `ibcmd` (по умолчанию `8.3.27.2074`)  
- ИБ на MS SQL (параметры в `.dev.env`)  
- Конфигуратор на целевой ИБ **закрыт** при build/dump/load  

## Установка

```powershell
git clone https://github.com/shadkonstantin/mcp-cfe-build.git
cd mcp-cfe-build
npm install
```

В корне **проекта с выгрузкой расширения** (там, где `src/` и будет `.cfe`) создайте `.dev.env` — см. [`.env.example`](.env.example).

## Cursor

`%USERPROFILE%\.cursor\mcp.json`:

```json
"cfe-build": {
  "command": "node",
  "args": [
    "C:\\path\\to\\mcp-cfe-build\\src\\index.js"
  ],
  "env": {
    "CFE_REPO_ROOT": "C:\\path\\to\\your-1c-extension-project"
  }
}
```

`CFE_REPO_ROOT` — каталог с `src/` и `.dev.env`, **не** обязательно сам клон mcp-cfe-build.

Reload MCP → вызовите `cfe_status`.

## Переменные окружения

Предпочтительно `CFE_*`. Алиасы `TPK_*` поддерживаются для совместимости со старыми `.dev.env`.

| Переменная | Смысл |
|---|---|
| `CFE_REPO_ROOT` | Корень проекта расширения |
| `CFE_SRC` / `CFE_OUT` | XML и выходной `.cfe` |
| `CFE_EXT_NAME` | Имя расширения |
| `CFE_SA_PWD` | Пароль SQL `sa` |
| `CFE_DB_*` / `CFE_IB_*` / `CFE_V8VERSION` / `CFE_IBCMD` | Подключение к ИБ |

Секреты в ответы MCP не попадают (редакция).

## Guardrails

- Protected extensions (по умолчанию имя расширения + `MCP_Сервер` + `RSVData`) — `cfe_load` только с `confirm=true`  
- `cfe_dump` + `replaceSrc` — только с `confirm=true`  
- Открытый `1cv8.exe` → отказ с `DesignerLocked`  

## Лицензия

MIT
