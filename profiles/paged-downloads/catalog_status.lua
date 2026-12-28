-- The server supplies codes only. Never display remote exception text or URLs.
local M={}
local names={yandex_books='Yandex',litres='LitRes',wb_books='WB',uploaded='YBX'}
local ru={yandex_books='Яндекс',litres='ЛитРес',wb_books='WB',uploaded='Файлы YBX'}
local labels={
  en={'Connect','Reconnect','Timed out','Unavailable','Partial list'},
  ru={'Подключите','Переподключите','Нет ответа','Недоступно','Список неполный'},
  kk={'Қосыңыз','Қайта қосыңыз','Жауап жоқ','Қолжетімсіз','Тізім толық емес'},
  uk={'Підключіть','Підключіть знову','Немає відповіді','Недоступно','Список неповний'},
  be={'Падключыце','Падключыце зноў','Няма адказу','Недаступна','Спіс няпоўны'},
  uz={'Ulang','Qayta ulang','Javob yoʻq','Mavjud emas','Roʻyxat toʻliq emas'},
  ky={'Туташтырыңыз','Кайра туташыңыз','Жооп жок','Жеткиликсиз','Тизме толук эмес'},
  tg={'Пайваст кунед','Аз нав пайваст кунед','Ҷавоб нест','Дастнорас','Рӯйхат нопурра'},
  hy={'Միացրեք','Կրկին միացրեք','Պատասխան չկա','Անհասանելի է','Ցանկը թերի է'},
  ka={'დაკავშირება','ხელახლა დაკავშირება','პასუხი არ არის','მიუწვდომელია','არასრული სია'},
  az={'Qoşun','Yenidən qoşun','Cavab yoxdur','Əlçatan deyil','Natamam siyahı'},
  tk={'Birikdiriň','Gaýtadan birikdiriň','Jogap ýok','Elýeterli däl','Doly däl sanaw'},
  ro={'Conectează','Reconectează','Fără răspuns','Indisponibil','Listă incompletă'},
}
local inactive={en='No active subscription',ru='Нет активной подписки',kk='Белсенді жазылым жоқ',
  uk='Немає активної підписки',be='Няма актыўнай падпіскі',uz='Faol obuna yoʻq',
  ky='Активдүү жазылуу жок',tg='Обуна фаъол нест',hy='Ակտիվ բաժանորդագրություն չկա',
  ka='აქტიური გამოწერა არ არის',az='Aktiv abunə yoxdur',tk='Işjeň abuna ýok',ro='Fără abonament activ'}
local codes={inactive=6,connect=1,reconnect=2,timeout=3,failed=4,incomplete=5}

local cards={['ybx-connect-books']='yandex_books',['ybx-connect-wb']='wb_books',
  ['ybx-connect-litres']='litres',['ybx-litres-inactive']='litres'}
function M.card(item) return item and cards[item.id] end

function M.read(data)
  local row=type(data.items)=='table' and data.items[1]
  local provider=type(row)=='table' and M.card(row)
  if provider and type(data.warning_reasons)~='table' then
    -- Legacy servers have no machine-readable distinction for expired sessions.
    return {source=provider,code=row.id=='ybx-litres-inactive' and 6 or 1,blocked=true,extra=0}
  end
  local warnings=data.warnings
  if type(warnings)~='table' or not next(warnings) then return data.incomplete==true or nil end
  if type(data.warning_reasons)~='table' then return true end
  local first,count,blocked=nil,0,true
  for _,source in ipairs(warnings) do
    local code=names[source] and codes[data.warning_reasons[source]]
    count=count+1
    if not code or (code>2 and code~=6) then blocked=false end
    if code and (not first or (code<=2 and first.code>2)) then first={source=source,code=code} end
  end
  if not first then return true end
  first.extra=count-1
  first.blocked=blocked
  return first
end

function M.text(status,lang,fallback)
  if type(status)~='table' then return fallback end
  local name=(lang=='ru' and ru or names)[status.source]
  if status.code==6 then return name..': '..(inactive[lang] or inactive.en) end
  local action=(labels[lang] or labels.en)[status.code]
  local line=status.code<=2 and (action..' '..name) or (name..': '..action)
  return line..(status.extra>0 and ' +'..status.extra or '')
end
return M
