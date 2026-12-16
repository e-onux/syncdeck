import type { SyncProfile } from '../types'

const labels = {
  tr: ['Profil ara', 'Profil bulunamadı', 'Son çalışma', 'Başarılı', 'Başarısız', 'Durduruldu', 'Kaydedilmedi', 'Değişiklikleri geri al', 'Kaydedilmemiş değişiklikler silinsin mi?', 'İstemci bulunamadı', 'Henüz test edilmedi', 'Zamanlama', 'Seçenekler'],
  en: ['Search profiles', 'No profiles found', 'Last run', 'Succeeded', 'Failed', 'Stopped', 'Unsaved', 'Undo changes', 'Discard unsaved changes?', 'Client not found', 'Not tested yet', 'Schedule', 'Options'],
  de: ['Profile suchen', 'Keine Profile gefunden', 'Letzter Lauf', 'Erfolgreich', 'Fehlgeschlagen', 'Gestoppt', 'Ungespeichert', 'Änderungen zurücksetzen', 'Ungespeicherte Änderungen verwerfen?', 'Client nicht gefunden', 'Noch nicht getestet', 'Zeitplan', 'Optionen'],
  es: ['Buscar perfiles', 'Sin resultados', 'Última ejecución', 'Correcta', 'Fallida', 'Detenida', 'Sin guardar', 'Deshacer cambios', '¿Descartar cambios sin guardar?', 'Cliente no encontrado', 'Sin probar', 'Horario', 'Opciones'],
  zh: ['搜索配置', '未找到配置', '上次运行', '成功', '失败', '已停止', '未保存', '撤销更改', '放弃未保存的更改？', '找不到客户端', '尚未测试', '计划', '选项'],
  ja: ['プロファイルを検索', '該当なし', '前回の実行', '成功', '失敗', '停止', '未保存', '変更を戻す', '未保存の変更を破棄しますか？', 'クライアントが見つかりません', '未テスト', 'スケジュール', 'オプション'],
  ru: ['Поиск профилей', 'Нет профилей', 'Последний запуск', 'Успешно', 'Ошибка', 'Остановлено', 'Не сохранено', 'Отменить изменения', 'Отменить несохранённые изменения?', 'Клиент не найден', 'Не проверено', 'Расписание', 'Параметры'],
  nl: ['Profielen zoeken', 'Geen profielen', 'Laatste uitvoering', 'Geslaagd', 'Mislukt', 'Gestopt', 'Niet opgeslagen', 'Wijzigingen terugdraaien', 'Niet-opgeslagen wijzigingen wissen?', 'Client niet gevonden', 'Nog niet getest', 'Planning', 'Opties'],
  ar: ['البحث في الملفات', 'لا توجد نتائج', 'آخر تشغيل', 'نجح', 'فشل', 'متوقف', 'غير محفوظ', 'تراجع عن التغييرات', 'تجاهل التغييرات غير المحفوظة؟', 'العميل غير موجود', 'لم يتم الاختبار', 'الجدولة', 'خيارات'],
}

export function workspaceCopy(language: keyof typeof labels) {
  const [search, empty, last, success, failure, stopped, unsaved, undo, discard, missing, untested, schedule, options] = labels[language]
  return { search, empty, last, success, failure, stopped, unsaved, undo, discard, missing, untested, schedule, options }
}

export function sameProfile(a: SyncProfile, b: SyncProfile) {
  return a.name === b.name && a.source === b.source && a.destination === b.destination &&
    a.mode === b.mode && a.enabled === b.enabled && a.extraArgs === b.extraArgs &&
    (a.intervalMinutes || 0) === (b.intervalMinutes || 0)
}

export function authMessage(message: string, language: keyof typeof labels) {
  const local = language === 'tr'
  if (message.includes('AUTH_PORT_BUSY')) return local
    ? '53682 numaralı port kullanımda. Önce diğer yetkilendirmeyi kapatıp tekrar dene.'
    : 'Port 53682 is busy. Close the other sign-in and retry.'
  if (message.includes('AUTH_BUSY')) return local ? 'Başka bir oturum açma işlemi sürüyor.' : 'Another sign-in is in progress.'
  if (message.includes('AUTH_TIMEOUT')) return local ? 'Oturum açma süresi doldu. Tekrar dene.' : 'Sign-in timed out. Try again.'
  if (message.includes('ONEDRIVE_SETUP')) return local
    ? 'OneDrive sürücüsü doğrulanamadı. Bağlantını kontrol edip tekrar dene.'
    : 'Could not verify the OneDrive drive. Check your connection and retry.'
  return local ? 'Oturum açılamadı. Eski giriş sekmesini kapatıp tekrar dene.' : 'Sign-in failed. Close the old sign-in tab and retry.'
}
