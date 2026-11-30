import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

const brand = Color(0xFF1F574A);
final money = NumberFormat.currency(locale: 'es_HN', symbol: 'L. ', decimalDigits: 2);
final dayFmt = DateFormat('dd/MM/yyyy');
final keyFmt = DateFormat('yyyy-MM-dd');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Db.instance.open();
  runApp(const VineApp());
}

class Db {
  Db._();
  static final instance = Db._();
  Database? _db;
  Database get db => _db!;

  Future<void> open() async {
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'secadora_el_vinedo.db'),
      version: 4,
      onCreate: (d, version) async {
        await d.execute('CREATE TABLE workers(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1)');
        await d.execute('CREATE TABLE tariffs(id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT NOT NULL, name TEXT NOT NULL, price REAL NOT NULL, active INTEGER NOT NULL DEFAULT 1)');
        await d.execute('CREATE TABLE work_days(id INTEGER PRIMARY KEY AUTOINCREMENT, work_date TEXT NOT NULL UNIQUE, note TEXT)');
        await d.execute('CREATE TABLE movements(id INTEGER PRIMARY KEY AUTOINCREMENT, day_id INTEGER NOT NULL, tariff_id INTEGER NOT NULL, code TEXT NOT NULL, name TEXT NOT NULL, qq REAL NOT NULL, rate REAL NOT NULL, total REAL NOT NULL, note TEXT)');
        await d.execute('CREATE TABLE shares(id INTEGER PRIMARY KEY AUTOINCREMENT, day_id INTEGER NOT NULL, worker_id INTEGER NOT NULL, weight REAL NOT NULL, amount REAL NOT NULL, UNIQUE(day_id,worker_id))');
        await d.execute('CREATE TABLE advances(id INTEGER PRIMARY KEY AUTOINCREMENT, worker_id INTEGER NOT NULL, advance_date TEXT NOT NULL, amount REAL NOT NULL, note TEXT)');
        await d.execute('CREATE TABLE weekly_payments(id INTEGER PRIMARY KEY AUTOINCREMENT, worker_id INTEGER NOT NULL, week_start TEXT NOT NULL, week_end TEXT NOT NULL, gross REAL NOT NULL, advances REAL NOT NULL, net REAL NOT NULL, paid_at TEXT NOT NULL, UNIQUE(worker_id,week_start,week_end))');
        final initial = [
          ['1','Movimiento 1',1.0], ['1.5','Movimiento 1.5',1.5],
          ['2','Movimiento 2',2.0], ['2.5','Movimiento 2.5',2.5],
          ['3','Movimiento 3',3.0], ['4','Movimiento 4',4.0],
          ['5','Movimiento 5',5.0], ['6','Movimiento 6',6.0],
          ['7','Movimiento 7',7.0], ['8','Movimiento 8',8.0],
          ['9','Movimiento 9',9.0], ['10','Movimiento 10',10.0],
          ['11','Movimiento 11',11.0], ['12','Movimiento 12',12.0],
        ];
        for (final t in initial) {
          await d.insert('tariffs', {'code':t[0], 'name':t[1], 'price':t[2], 'active':1});
        }
      },
      onUpgrade: (d, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          final additions = [
            ['8','Movimiento 8',8.0], ['9','Movimiento 9',9.0],
            ['10','Movimiento 10',10.0], ['11','Movimiento 11',11.0],
            ['12','Movimiento 12',12.0],
          ];
          for (final t in additions) {
            final found = await d.query('tariffs', where: 'code=?', whereArgs: [t[0]]);
            if (found.isEmpty) {
              await d.insert('tariffs', {
                'code': t[0], 'name': t[1], 'price': t[2], 'active': 1
              });
            }
          }
        }
        if (oldVersion < 3) {
          // Earlier database upgrade placeholder.
        }
        if (oldVersion < 4) {
          // Each movement costs its numeric code: 1.5 = L1.50, 2 = L2.00, etc.
          for (final t in [
            ['1', 1.0], ['1.5', 1.5], ['2', 2.0], ['2.5', 2.5],
            ['3', 3.0], ['4', 4.0], ['5', 5.0], ['6', 6.0],
            ['7', 7.0], ['8', 8.0], ['9', 9.0], ['10', 10.0],
            ['11', 11.0], ['12', 12.0],
          ]) {
            await d.update('tariffs', {'price': t[1]}, where: 'code=?', whereArgs: [t[0]]);
          }
        }
      },
    );
  }

  Future<List<Map<String,Object?>>> list(String table, {String? where, List<Object?>? args, String order='id'}) =>
      db.query(table, where:where, whereArgs:args, orderBy:order);

  Future<int> addWorker(String name) => db.insert('workers', {'name':name.trim(),'active':1});

  Future<int> getDayId(DateTime date) async {
    final k=keyFmt.format(date);
    final rows=await db.query('work_days',where:'work_date=?',whereArgs:[k]);
    if(rows.isNotEmpty) return rows.first['id'] as int;
    return db.insert('work_days', {'work_date':k});
  }

  Future<void> addMovement(DateTime date, Map<String,Object?> tariff, double qq, String note) async {
    await db.transaction((txn) async {
      final k=keyFmt.format(date);
      final rows=await txn.query('work_days',where:'work_date=?',whereArgs:[k]);
      final dayId=rows.isEmpty ? await txn.insert('work_days',{'work_date':k}) : rows.first['id'] as int;
      final rate=(tariff['price'] as num).toDouble();
      await txn.insert('movements',{
        'day_id':dayId,'tariff_id':tariff['id'],'code':tariff['code'],
        'name':tariff['name'],'qq':qq,'rate':rate,'total':qq*rate,'note':note
      });
      final existing=await txn.query('shares',where:'day_id=?',whereArgs:[dayId]);
      if(existing.isEmpty){
        final workers=await txn.query('workers',where:'active=1');
        for(final w in workers){
          await txn.insert('shares',{'day_id':dayId,'worker_id':w['id'],'weight':1.0,'amount':0.0});
        }
      }
      await _recalculate(txn,dayId);
    });
  }

  Future<void> _recalculate(Transaction txn, int dayId) async {
    final totalRows=await txn.rawQuery('SELECT COALESCE(SUM(total),0) AS v FROM movements WHERE day_id=?',[dayId]);
    final total=(totalRows.first['v'] as num).toDouble();
    final shares=await txn.query('shares',where:'day_id=? AND weight>0',whereArgs:[dayId]);
    final sumWeight=shares.fold<double>(0,(s,r)=>s+(r['weight'] as num).toDouble());
    if(sumWeight<=0) {
      await txn.update('shares',{'amount':0.0},where:'day_id=?',whereArgs:[dayId]);
      return;
    }
    final computed=<int,double>{};
    for(final s in shares){
      final id=s['worker_id'] as int;
      final w=(s['weight'] as num).toDouble();
      computed[id]=double.parse((total*w/sumWeight).toStringAsFixed(2));
    }
    final rounded=computed.values.fold<double>(0,(s,v)=>s+v);
    if(computed.isNotEmpty){
      final largest=shares.reduce((a,b)=>(a['weight'] as num)>=(b['weight'] as num)?a:b)['worker_id'] as int;
      computed[largest]=double.parse((computed[largest]!+total-rounded).toStringAsFixed(2));
    }
    for(final e in computed.entries){
      await txn.update('shares',{'amount':e.value},where:'day_id=? AND worker_id=?',whereArgs:[dayId,e.key]);
    }
    await txn.update('shares',{'amount':0.0},where:'day_id=? AND weight<=0',whereArgs:[dayId]);
  }

  Future<double> dayTotal(DateTime date) async {
    final rows=await db.rawQuery('SELECT COALESCE(SUM(m.total),0) v FROM movements m JOIN work_days d ON d.id=m.day_id WHERE d.work_date=?',[keyFmt.format(date)]);
    return (rows.first['v'] as num).toDouble();
  }

  Future<List<Map<String,Object?>>> dayMovements(DateTime date) async =>
      db.rawQuery('SELECT m.*,t.name AS tariff_name FROM movements m JOIN work_days d ON d.id=m.day_id LEFT JOIN tariffs t ON t.id=m.tariff_id WHERE d.work_date=? ORDER BY m.id DESC',[keyFmt.format(date)]);

  Future<void> saveWeights(DateTime date, Map<int,double> weights) async {
    await db.transaction((txn) async {
      final k=keyFmt.format(date);
      final rows=await txn.query('work_days',where:'work_date=?',whereArgs:[k]);
      if(rows.isEmpty) return;
      final dayId=rows.first['id'] as int;
      for(final e in weights.entries){
        final found=await txn.query('shares',where:'day_id=? AND worker_id=?',whereArgs:[dayId,e.key]);
        if(found.isEmpty){
          await txn.insert('shares',{'day_id':dayId,'worker_id':e.key,'weight':e.value,'amount':0.0});
        }else{
          await txn.update('shares',{'weight':e.value},where:'day_id=? AND worker_id=?',whereArgs:[dayId,e.key]);
        }
      }
      await _recalculate(txn,dayId);
    });
  }

  Future<List<Map<String,Object?>>> dailyShares(DateTime date) async =>
      db.rawQuery('SELECT w.id worker_id,w.name,s.weight,s.amount FROM shares s JOIN work_days d ON d.id=s.day_id JOIN workers w ON w.id=s.worker_id WHERE d.work_date=? ORDER BY w.name',[keyFmt.format(date)]);

  Future<List<Map<String,Object?>>> weeklyRows(DateTime start) async {
    // La semana siempre se calcula de domingo a sábado.
    final sunday = DateTime(start.year, start.month, start.day)
        .subtract(Duration(days: start.weekday % 7));
    final end=sunday.add(const Duration(days:6));
    return db.rawQuery('''
      SELECT w.id worker_id,w.name,
      COALESCE((SELECT SUM(s.amount) FROM shares s JOIN work_days d ON d.id=s.day_id WHERE s.worker_id=w.id AND d.work_date BETWEEN ? AND ?),0) gross,
      COALESCE((SELECT SUM(a.amount) FROM advances a WHERE a.worker_id=w.id AND a.advance_date BETWEEN ? AND ?),0) advances,
      (SELECT COUNT(*) FROM weekly_payments wp WHERE wp.worker_id=w.id AND wp.week_start=? AND wp.week_end=?) paid
      FROM workers w WHERE w.active=1 ORDER BY w.name
    ''',[keyFmt.format(sunday),keyFmt.format(end),keyFmt.format(sunday),keyFmt.format(end),keyFmt.format(sunday),keyFmt.format(end)]);
  }

  Future<void> addAdvance(int workerId, DateTime date, double amount, String note) async {
    await db.insert('advances',{'worker_id':workerId,'advance_date':keyFmt.format(date),'amount':amount,'note':note});
  }

  Future<void> payWeek(DateTime start, Map<String,Object?> row) async {
    final sunday = DateTime(start.year, start.month, start.day)
        .subtract(Duration(days: start.weekday % 7));
    final end=sunday.add(const Duration(days:6));
    final gross=(row['gross'] as num).toDouble();
    final advances=(row['advances'] as num).toDouble();
    final net=(gross-advances).clamp(0.0,double.infinity);
    await db.insert('weekly_payments',{
      'worker_id':row['worker_id'],'week_start':keyFmt.format(sunday),'week_end':keyFmt.format(end),
      'gross':gross,'advances':advances,'net':net,'paid_at':DateTime.now().toIso8601String()
    },conflictAlgorithm:ConflictAlgorithm.replace);
  }

  Future<Map<String,Object?>> backup() async {
    final result=<String,Object?>{};
    for(final table in ['workers','tariffs','work_days','movements','shares','advances','weekly_payments']){
      result[table]=await db.query(table);
    }
    result['backup_created_at']=DateTime.now().toIso8601String();
    return result;
  }

  Future<void> restore(Map<String,dynamic> data) async {
    await db.transaction((txn) async {
      for(final table in ['workers','tariffs','work_days','movements','shares','advances','weekly_payments']){
        await txn.delete(table);
      }
      for(final table in ['workers','tariffs','work_days','movements','shares','advances','weekly_payments']){
        final items=(data[table] as List?) ?? [];
        for(final item in items){
          await txn.insert(table,Map<String,Object?>.from(item as Map));
        }
      }
    });
  }
}

class VineApp extends StatelessWidget {
  const VineApp({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(
    debugShowCheckedModeBanner:false,
    title:'Secadora El Viñedo',
    theme:ThemeData(colorScheme:ColorScheme.fromSeed(seedColor:brand),useMaterial3:true,scaffoldBackgroundColor:const Color(0xFFF5F7F5)),
    home:const MainPage(),
  );
}

class MainPage extends StatefulWidget {
  const MainPage({super.key});
  @override State<MainPage> createState()=>_MainPageState();
}
class _MainPageState extends State<MainPage>{
  int index=0;
  final pages=const [HomeTab(),WorkersTab(),RatesTab(),DailyTab(),WeekTab(),BackupTab()];
  final titles=['Resumen','Trabajadores','Tarifas','Registro diario','Pago semanal','Respaldo'];
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text('SECADORA EL VIÑEDO'),backgroundColor:Colors.white),
    body:pages[index],
    bottomNavigationBar:NavigationBar(selectedIndex:index,onDestinationSelected:(v)=>setState(()=>index=v),
      destinations:const[
        NavigationDestination(icon:Icon(Icons.home_outlined),label:'Inicio'),
        NavigationDestination(icon:Icon(Icons.groups_outlined),label:'Personal'),
        NavigationDestination(icon:Icon(Icons.price_change_outlined),label:'Tarifas'),
        NavigationDestination(icon:Icon(Icons.add_circle_outline),label:'Registrar'),
        NavigationDestination(icon:Icon(Icons.payments_outlined),label:'Semana'),
        NavigationDestination(icon:Icon(Icons.backup_outlined),label:'Respaldo'),
      ]),
  );
}

class HomeTab extends StatefulWidget{const HomeTab({super.key});@override State<HomeTab> createState()=>_HomeTabState();}
class _HomeTabState extends State<HomeTab>{
  double total=0;int workers=0,moves=0;List<Map<String,Object?>> shares=[];
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    total=await Db.instance.dayTotal(DateTime.now());
    final w=await Db.instance.db.rawQuery('SELECT COUNT(*) c FROM workers WHERE active=1');
    final m=await Db.instance.db.rawQuery('SELECT COUNT(*) c FROM movements m JOIN work_days d ON d.id=m.day_id WHERE d.work_date=?',[keyFmt.format(DateTime.now())]);
    shares=await Db.instance.dailyShares(DateTime.now());
    if(mounted)setState((){workers=(w.first['c'] as int);moves=(m.first['c'] as int);});
  }
  @override Widget build(BuildContext context)=>RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
    Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(color:brand,borderRadius:BorderRadius.circular(20)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('GANANCIA DE LA CUADRILLA HOY',style:TextStyle(color:Colors.white70,fontWeight:FontWeight.w600)),
      const SizedBox(height:10),Text(money.format(total),style:const TextStyle(color:Colors.white,fontSize:30,fontWeight:FontWeight.bold)),
      Text(dayFmt.format(DateTime.now()),style:const TextStyle(color:Colors.white70)),
    ])),
    const SizedBox(height:12),Row(children:[_stat('Trabajadores','$workers',Icons.groups),const SizedBox(width:10),_stat('Movimientos','$moves',Icons.list_alt)]),
    const SizedBox(height:18),const Text('Ganancia de cada trabajador hoy',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
    if(shares.isEmpty)const Padding(padding:EdgeInsets.all(18),child:Text('Registra movimientos y configura la participación de la cuadrilla.')),
    for(final s in shares)Card(child:ListTile(title:Text('${s['name']}'),subtitle:Text('Participación: ${s['weight']}'),trailing:Text(money.format(s['amount']),style:const TextStyle(fontWeight:FontWeight.bold)))),
    const Card(child:ListTile(leading:Icon(Icons.wifi_off),title:Text('Trabaja sin internet'),subtitle:Text('Los registros se guardan en este teléfono.'))),
  ]));
  Widget _stat(String label,String value,IconData icon)=>Expanded(child:Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:brand),Text(value,style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),Text(label)]))));
}

class WorkersTab extends StatefulWidget{const WorkersTab({super.key});@override State<WorkersTab> createState()=>_WorkersTabState();}
class _WorkersTabState extends State<WorkersTab>{
  final ctrl=TextEditingController();List<Map<String,Object?>> rows=[];
  @override void initState(){super.initState();load();}
  Future<void> load()async{rows=await Db.instance.list('workers',where:'active=1',order:'name');if(mounted)setState((){});}
  Future<void> add()async{if(ctrl.text.trim().isEmpty)return;await Db.instance.addWorker(ctrl.text);ctrl.clear();await load();}
  Future<void> removeWorker(Map<String,Object?> w)async{
    await Db.instance.db.update('workers',{'active':0},where:'id=?',whereArgs:[w['id']]);
    await load();
  }
  @override Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.all(16),child:Column(children:[
    const Text('Registra una sola vez a todos los integrantes de la cuadrilla. No necesitan cuentas personales.',style:TextStyle(fontSize:15)),
    const SizedBox(height:12),Row(children:[Expanded(child:TextField(controller:ctrl,decoration:const InputDecoration(labelText:'Nombre del trabajador',border:OutlineInputBorder()))),const SizedBox(width:8),FilledButton(onPressed:add,child:const Icon(Icons.add))]),
    const SizedBox(height:10),Expanded(child:rows.isEmpty?const Center(child:Text('Agrega el primer trabajador.')):ListView(children:[
      for(final w in rows)Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person)),title:Text(w['name'] as String),trailing:IconButton(icon:const Icon(Icons.person_remove_outlined),onPressed:()=>removeWorker(w))))
    ]))
  ]));
}

class RatesTab extends StatefulWidget{const RatesTab({super.key});@override State<RatesTab> createState()=>_RatesTabState();}
class _RatesTabState extends State<RatesTab>{
  List<Map<String,Object?>> rows=[];
  @override void initState(){super.initState();load();}
  Future<void> load()async{rows=await Db.instance.list('tariffs',where:'active=1',order:'CAST(code AS REAL)');if(mounted)setState((){});}
  Future<void> edit(Map<String,Object?> t)async{
    final c=TextEditingController(text:(t['price'] as num).toString());
    final v=await showDialog<double>(context:context,builder:(ctx)=>AlertDialog(title:Text(t['name'] as String),content:TextField(controller:c,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Tarifa por QQ (L.)')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,double.tryParse(c.text.replaceAll(',','.'))),child:const Text('Guardar'))]));
    if(v!=null&&v>=0){await Db.instance.db.update('tariffs',{'price':v},where:'id=?',whereArgs:[t['id']]);await load();}
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Tarifas iniciales tomadas de tu Excel. Puedes modificarlas. Cada movimiento conserva la tarifa aplicada al momento de registrarlo.',style:TextStyle(fontSize:15)),
    for(final t in rows)Card(child:ListTile(title:Text('${t['name']}  · código ${t['code']}'),subtitle:const Text('Precio por QQ'),trailing:TextButton(onPressed:()=>edit(t),child:Text(money.format(t['price'])))))
  ]);
}

class DailyTab extends StatefulWidget{const DailyTab({super.key});@override State<DailyTab> createState()=>_DailyTabState();}
class _DailyTabState extends State<DailyTab>{
  DateTime date=DateTime.now();List<Map<String,Object?>> tariffs=[],workers=[],movements=[],shares=[];
  int? selected;final qq=TextEditingController();final note=TextEditingController();double total=0;
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    tariffs=await Db.instance.list('tariffs',where:'active=1',order:'CAST(code AS REAL)');
    workers=await Db.instance.list('workers',where:'active=1',order:'name');
    movements=await Db.instance.dayMovements(date);shares=await Db.instance.dailyShares(date);total=await Db.instance.dayTotal(date);
    if(selected==null&&tariffs.isNotEmpty)selected=tariffs.first['id'] as int;
    if(mounted)setState((){});
  }
  Future<void> pickDate()async{final d=await showDatePicker(context:context,initialDate:date,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null){date=d;await load();}}
  Future<void> add()async{
    final q=double.tryParse(qq.text.trim().replaceAll(',','.'));
    if(selected==null||q==null||q<=0){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Selecciona un movimiento e ingresa QQ válido.')));return;}
    final t=tariffs.firstWhere((x)=>x['id']==selected);
    await Db.instance.addMovement(date,t,q,note.text.trim());qq.clear();note.clear();await load();
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Movimiento guardado.')));
  }
  Future<void> editShares()async{
    if(workers.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Primero registra los trabajadores.')));return;}
    final existing={for(final s in shares)(s['worker_id'] as int):(s['weight'] as num).toDouble()};
    final ctrls=<int,TextEditingController>{};
    for(final w in workers){final id=w['id'] as int;ctrls[id]=TextEditingController(text:(existing[id]??1.0).toString());}
    final result=await showDialog<Map<int,double>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(
      title:const Text('Participación de hoy'),
      content:SizedBox(width:380,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('1 = jornada completa · 0.5 = medio día · 0 = no participó. Puedes usar otros valores.'),
        for(final w in workers)Padding(padding:const EdgeInsets.only(top:8),child:TextField(controller:ctrls[w['id'] as int],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:w['name'] as String)))
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),FilledButton(onPressed:(){
        final out=<int,double>{};
        for(final e in ctrls.entries){final v=double.tryParse(e.value.text.replaceAll(',','.'));if(v==null||v<0)return;out[e.key]=v;}
        Navigator.pop(ctx,out);
      },child:const Text('Guardar reparto'))]
    )));
    if(result!=null){await Db.instance.saveWeights(date,result);await load();}
    for(final c in ctrls.values){c.dispose();}
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
    ListTile(contentPadding:EdgeInsets.zero,title:const Text('Fecha de trabajo'),subtitle:Text(dayFmt.format(date)),trailing:IconButton(onPressed:pickDate,icon:const Icon(Icons.calendar_month))),
    DropdownButtonFormField<int>(value:selected,decoration:const InputDecoration(labelText:'Tipo de movimiento'),items:[for(final t in tariffs)DropdownMenuItem(value:t['id'] as int,child:Text('${t['name']} · ${money.format(t['price'])}/QQ'))],onChanged:(v)=>setState(()=>selected=v)),
    const SizedBox(height:10),TextField(controller:qq,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'QQ (quintales)',hintText:'Ej. 12.5')),
    const SizedBox(height:10),TextField(controller:note,decoration:const InputDecoration(labelText:'Observación (opcional)')),
    const SizedBox(height:10),FilledButton.icon(onPressed:add,icon:const Icon(Icons.save),label:const Text('Guardar movimiento')),
    const SizedBox(height:16),Card(child:ListTile(title:const Text('Total generado por la cuadrilla'),trailing:Text(money.format(total),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17)))),
    Row(children:[const Expanded(child:Text('Movimientos registrados',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16))),Text('${movements.length}')]),
    for(final m in movements)Card(child:ListTile(title:Text('${m['name']} · ${m['qq']} QQ'),subtitle:Text('${money.format(m['rate'])} por QQ  •  ${m['note']??''}'),trailing:Text(money.format(m['total'])))),
    const SizedBox(height:12),FilledButton.tonalIcon(onPressed:editShares,icon:const Icon(Icons.groups),label:const Text('Editar participación de trabajadores')),
    const SizedBox(height:8),const Text('Ganancia individual de esta fecha',style:TextStyle(fontWeight:FontWeight.bold,fontSize:16)),
    for(final s in shares)Card(child:ListTile(title:Text('${s['name']}'),subtitle:Text('Participación: ${s['weight']}'),trailing:Text(money.format(s['amount'])))),
  ]);
}

class WeekTab extends StatefulWidget{const WeekTab({super.key});@override State<WeekTab> createState()=>_WeekTabState();}
class _WeekTabState extends State<WeekTab>{
  // La semana inicia siempre en domingo y termina en sábado.
  DateTime _sundayOf(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: day.weekday % 7));
  }

  DateTime start = DateTime.now().subtract(
    Duration(days: DateTime.now().weekday % 7),
  );

  List<Map<String,Object?>> rows=[];
  @override void initState(){super.initState();load();}

  Future<void> load()async{
    start = _sundayOf(start);
    rows=await Db.instance.weeklyRows(start);
    if(mounted)setState((){});
  }

  Future<void> chooseStart()async{
    final d=await showDatePicker(
      context:context,
      initialDate:start,
      firstDate:DateTime(2020),
      lastDate:DateTime(2100),
    );
    if(d!=null){
      start=_sundayOf(d);
      await load();
    }
  }

  Future<void> advance(Map<String,Object?> r)async{
    final c=TextEditingController();final n=TextEditingController();
    final v=await showDialog<double>(context:context,builder:(ctx)=>AlertDialog(title:Text('Anticipo: ${r['name']}'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:c,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Monto (L.)')),TextField(controller:n,decoration:const InputDecoration(labelText:'Observación (opcional)'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,double.tryParse(c.text.replaceAll(',','.'))),child:const Text('Guardar'))]));
    if(v!=null&&v>0){await Db.instance.addAdvance(r['worker_id'] as int,DateTime.now(),v,n.text);await load();}
  }

  Future<void> pay(Map<String,Object?> r)async{
    final paid=(r['paid'] as int)>0;
    if(paid){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Esta semana ya aparece pagada.')));return;}
    final gross=(r['gross'] as num).toDouble(),adv=(r['advances'] as num).toDouble(),net=(gross-adv).clamp(0.0,double.infinity);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Confirmar pago a ${r['name']}'),content:Text('Ganado: ${money.format(gross)}\\nAnticipos: ${money.format(adv)}\\nNeto a pagar: ${money.format(net)}'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Marcar pagado'))]));
    if(ok==true){await Db.instance.payWeek(start,r);await load();}
  }

  @override Widget build(BuildContext context){
    final end=start.add(const Duration(days:6));
    final grossTotal=rows.fold<double>(0,(s,r)=>s+(r['gross'] as num).toDouble());
    final advanceTotal=rows.fold<double>(0,(s,r)=>s+(r['advances'] as num).toDouble());
    return ListView(padding:const EdgeInsets.all(16),children:[
      ListTile(contentPadding:EdgeInsets.zero,title:const Text('Período de 7 días'),subtitle:Text('${dayFmt.format(start)} – ${dayFmt.format(end)}'),trailing:IconButton(onPressed:chooseStart,icon:const Icon(Icons.calendar_month))),
      Card(color:brand,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('TOTAL DE LA CUADRILLA',style:TextStyle(color:Colors.white70)),Text(money.format(grossTotal),style:const TextStyle(color:Colors.white,fontSize:25,fontWeight:FontWeight.bold)),
        Text('Anticipos: ${money.format(advanceTotal)}',style:const TextStyle(color:Colors.white70))
      ]))),
      const Text('Liquidación por trabajador',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
      for(final r in rows)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text(r['name'] as String,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16))),if((r['paid'] as int)>0)const Chip(label:Text('PAGADO'))]),
        Text('Ganado: ${money.format(r['gross'])}'),Text('Anticipos: ${money.format(r['advances'])}'),
        Text('Saldo: ${money.format(((r['gross'] as num)-(r['advances'] as num)).clamp(0.0,double.infinity))}',style:const TextStyle(fontWeight:FontWeight.bold)),
        const SizedBox(height:6),Wrap(spacing:8,children:[
          OutlinedButton.icon(onPressed:()=>advance(r),icon:const Icon(Icons.add),label:const Text('Registrar anticipo')),
          FilledButton.icon(onPressed:(r['paid'] as int)>0?null:()=>pay(r),icon:const Icon(Icons.check),label:const Text('Marcar pagado'))
        ])
      ]))),
      const Text('La semana inicia el domingo y termina el sábado. Se acumulan los movimientos y anticipos registrados dentro de esas fechas.',style:TextStyle(color:Colors.black54))
    ]);
  }
}

class BackupTab extends StatelessWidget{
  const BackupTab({super.key});
  Future<void> exportBackup(BuildContext context)async{
    final data=await Db.instance.backup();
    final dir=await getTemporaryDirectory();
    final file=File(p.join(dir.path,'respaldo_secadora_el_vinedo_${DateTime.now().millisecondsSinceEpoch}.json'));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    await Share.shareXFiles([XFile(file.path)],text:'Respaldo Secadora El Viñedo');
  }
  Future<void> restoreBackup(BuildContext context) async {
    final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],withData:true);
    if(picked==null) return;
    try {
      final bytes=picked.files.single.bytes;
      final path=picked.files.single.path;
      final content=bytes!=null?utf8.decode(bytes):await File(path!).readAsString();
      final decoded=jsonDecode(content) as Map<String,dynamic>;
      final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Restaurar respaldo'),
        content:const Text('Esta acción reemplazará los datos actuales de la aplicación por los datos del respaldo seleccionado. ¿Deseas continuar?'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Restaurar'))]
      ));
      if(confirm==true){
        await Db.instance.restore(decoded);
        if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Respaldo restaurado correctamente.')));
      }
    } catch(e) {
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('No se pudo restaurar el archivo: $e')));
    }
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
    const Icon(Icons.backup,size:54,color:brand),const SizedBox(height:12),
    const Text('Copia de seguridad',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    const Text('Guarda una copia con trabajadores, tarifas, movimientos, participaciones, anticipos y pagos. Puedes usarla para recuperar los datos en este teléfono o trasladarlos a otro.'),
    const SizedBox(height:18),FilledButton.icon(onPressed:()=>exportBackup(context),icon:const Icon(Icons.ios_share),label:const Text('Exportar respaldo')),
    const SizedBox(height:10),OutlinedButton.icon(onPressed:()=>restoreBackup(context),icon:const Icon(Icons.restore),label:const Text('Restaurar respaldo')),
    const SizedBox(height:12),const Text('Guarda respaldos frecuentes en un lugar seguro. Restaurar reemplaza la información que exista actualmente en la aplicación.',style:TextStyle(color:Colors.black54))
  ]);
}
