const express = require('express');
const { pool } = require('./db');
const logger = require('./logger');

const app = express();

app.use(express.json());
app.use(logger('orders'));

app.get('/healthz', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ok' });
  } catch {
    res.status(503).json({ status: 'degraded' });
  }
});

app.get('/readyz', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ok' });
  } catch {
    res.status(503).json({ status: 'not-ready' });
  }
});

app.get('/api/orders', async (_req, res) => {
  const r = await pool.query(
    `SELECT
       p.id,
       p.cliente_id,
       c.nombre AS cliente,
       p.fecha,
       p.total,

       json_agg(
         json_build_object(
           'id', i.id,
           'id_catalog', i.id_catalog,
           'producto', pr.nombre,
           'cantidad', i.cantidad,
           'precio_unitario', i.precio_unitario,
           'subtotal', i.subtotal
         )
       ) AS items

     FROM pedidos p

     JOIN clientes c
       ON c.id = p.cliente_id

     JOIN pedido_items i
       ON i.pedido_id = p.id

     JOIN productos pr
       ON pr.id = i.id_catalog

     GROUP BY
       p.id,
       c.nombre

     ORDER BY p.id DESC`
  );

  res.json(r.rows);
});

app.get('/api/orders/:id', async (req, res) => {

  const r = await pool.query(
    'SELECT * FROM pedidos WHERE id=$1',
    [req.params.id]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Pedido no encontrado'
    });
  }

  const items = await pool.query(
    `SELECT
       i.*,
       pr.nombre AS producto

     FROM pedido_items i

     JOIN productos pr
       ON pr.id = i.id_catalog

     WHERE i.pedido_id=$1`,
    [req.params.id]
  );

  res.json({
    ...r.rows[0],
    items: items.rows
  });
});

app.post('/api/orders', async (req, res) => {

  const {
    cliente_id,
    items
  } = req.body;

  if (
    !cliente_id ||
    !Array.isArray(items) ||
    items.length === 0
  ) {
    return res.status(400).json({
      error:
        'cliente_id y al menos un item son obligatorios'
    });
  }

  const client = await pool.connect();

  try {

    await client.query('BEGIN');

    const cli = await client.query(
      'SELECT id FROM clientes WHERE id=$1',
      [cliente_id]
    );

    if (!cli.rowCount) {

      await client.query('ROLLBACK');

      return res.status(404).json({
        error: 'Cliente no encontrado'
      });
    }

    const ped = await client.query(
      `INSERT INTO pedidos
       (cliente_id, total)
       VALUES ($1,0)
       RETURNING id`,
      [cliente_id]
    );

    const pedidoId = ped.rows[0].id;

    let total = 0;

    for (const it of items) {

      const prod = await client.query(
        `SELECT
           id,
           precio,
           stock
         FROM productos
         WHERE id=$1`,
        [it.id_catalog]
      );

      if (!prod.rowCount) {

        await client.query('ROLLBACK');

        return res.status(404).json({
          error:
            `Producto ${it.id_catalog} no existe`
        });
      }

      const cantidad =
        Number(it.cantidad) || 1;

      const precio =
        Number(prod.rows[0].precio);

      const subtotal =
        precio * cantidad;

      total += subtotal;

      await client.query(
        `INSERT INTO pedido_items
         (
           pedido_id,
           id_catalog,
           cantidad,
           precio_unitario,
           subtotal
         )
         VALUES ($1,$2,$3,$4,$5)`,
        [
          pedidoId,
          it.id_catalog,
          cantidad,
          precio,
          subtotal
        ]
      );

      await client.query(
        `UPDATE productos
         SET stock =
           GREATEST(stock - $1,0)
         WHERE id=$2`,
        [
          cantidad,
          it.id_catalog
        ]
      );
    }

    await client.query(
      'UPDATE pedidos SET total=$1 WHERE id=$2',
      [
        total,
        pedidoId
      ]
    );

    await client.query('COMMIT');

    res.status(201).json({
      id: pedidoId,
      cliente_id,
      total,
      items
    });

  } catch (e) {

    await client.query('ROLLBACK');

    throw e;

  } finally {

    client.release();
  }
});

app.listen(3000, () => {
  console.log('orders escuchando en 3000');
});
