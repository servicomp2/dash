// Flujo del SDK contra la API de pruebas (lo lanza tests/probar.sh)
const assert = require('node:assert/strict');
const { DASH_API } = require(process.env.SDK);

(async () => {
    const api = new DASH_API(process.env.BASE, { realtime: true, pollingInterval: 200 });
    await api.auth.login('ana@prueba.test', 'Ana-nueva-clave-1');
    assert.ok(api.notas, 'las tablas se descubren al iniciar sesión');
    assert.equal(api.privado, undefined, 'las tablas vedadas no aparecen');

    const cambios = [];
    const salir = api.notas.on(records => cambios.push(records.length));
    await new Promise(r => setTimeout(r, 500));
    const inicial = (await api.notas.listar({ forceRefresh: true })).records.length;

    const id = await api.notas.crear({ texto: 'desde el SDK' });
    await new Promise(r => setTimeout(r, 700));
    assert.ok(cambios.includes(inicial + 1), 'el tiempo real avisa del alta');

    const filtrado = await api.notas.listar({ where: { texto: 'desde el SDK' } });
    assert.equal(filtrado.records.length, 1, 'el filtro no usa la caché');
    const dos = await api.notas.listar({ where: { texto: 'desde el SDK', veces: 0 }, order: 'id,desc' });
    assert.equal(dos.records.length, 1, 'varios filtros a la vez');

    await api.notas.actualizarParcial(id, { texto: 'cambiada' });
    assert.equal((await api.notas.obtener(id)).texto, 'cambiada');
    await api.notas.incrementar(id, { veces: 2 });
    assert.equal((await api.notas.obtener(id)).veces, 2);
    assert.equal(await api.notas.eliminar(id), 1);
    await assert.rejects(api.notas.obtener(id), 'la nota borrada ya no existe');

    salir();
    api.stopRealtime();
    await api.auth.logout();
    assert.equal(api.auth.isAuthenticated(), false);
    process.exit(0);
})().catch(error => {
    console.error('        SDK:', error.message);
    process.exit(1);
});
