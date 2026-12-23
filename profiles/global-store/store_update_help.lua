-- Only staged into the existing Global Store product; no network or private state.
local copy={
  en={"Open YBX in the InkApp Store on your reader to check for updates. Do not uninstall YBX.","Update source unknown. Do not install a different edition."},
  ru={"Откройте YBX в магазине InkApp на ридере и проверьте обновления. Не удаляйте YBX.","Источник обновления неизвестен. Не устанавливайте другую редакцию."},
  kk={"Жаңартуды тексеру үшін ридердегі InkApp дүкенінен YBX-ті ашыңыз. YBX-ті өшірмеңіз.","Жаңарту көзі белгісіз. Басқа нұсқаны орнатпаңыз."},
  uk={"Відкрийте YBX у магазині InkApp на рідері та перевірте оновлення. Не видаляйте YBX.","Джерело оновлення невідоме. Не встановлюйте іншу редакцію."},
  be={"Адкрыйце YBX у краме InkApp на рыдары і праверце абнаўленні. Не выдаляйце YBX.","Крыніца абнаўлення невядомая. Не ўсталёўвайце іншую рэдакцыю."},
  uz={"Yangilanishni tekshirish uchun qurilmadagi InkApp do‘konida YBX-ni oching. YBX-ni o‘chirmang.","Yangilanish manbai noma’lum. Boshqa nashrni o‘rnatmang."},
  ky={"Жаңыртууну текшерүү үчүн ридердеги InkApp дүкөнүнөн YBXти ачыңыз. YBXти өчүрбөңүз.","Жаңыртуунун булагы белгисиз. Башка чыгарылышты орнотпоңуз."},
  tg={"Барои санҷиши навсозӣ YBX-ро дар мағозаи InkApp-и дастгоҳ кушоед. YBX-ро нест накунед.","Манбаи навсозӣ номаълум аст. Нашри дигарро насб накунед."},
  hy={"Թարմացումը ստուգելու համար սարքի InkApp խանութում բացեք YBX-ը։ Մի՛ հեռացրեք YBX-ը։","Թարմացման աղբյուրն անհայտ է։ Այլ տարբերակ մի՛ տեղադրեք։"},
  ka={"განახლების შესამოწმებლად მოწყობილობის InkApp მაღაზიაში გახსენით YBX. არ წაშალოთ YBX.","განახლების წყარო უცნობია. არ დააყენოთ სხვა გამოცემა."},
  az={"Yeniləməni yoxlamaq üçün cihazda InkApp mağazasında YBX-i açın. YBX-i silməyin.","Yeniləmə mənbəyi məlum deyil. Başqa buraxılışı quraşdırmayın."},
  tk={"Täzelenmäni barlamak üçin enjamdaky InkApp dükanynda YBX-i açyň. YBX-i pozmaň.","Täzelenme çeşmesi näbelli. Başga görnüşi gurnamaň."},
  ro={"Pentru actualizări, deschide YBX în magazinul InkApp de pe cititor. Nu dezinstala YBX.","Sursa actualizării este necunoscută. Nu instala altă ediție."},
}
return function(lang,store) return (copy[lang] or copy.en)[store and 1 or 2] end
