TRUNCATE pedido_items, pedidos, clientes, productos RESTART IDENTITY CASCADE;

INSERT INTO productos (nombre, precio, stock, descripcion) VALUES
('Cafe Aurora Tarrazu 340g',6500.00,120,'Tueste medio, notas citricas'),
('Cafe Aurora Tres Rios 340g',6800.00,95,'Tueste medio-oscuro, cuerpo alto'),
('Cafe Aurora Dota Honey 340g',7900.00,70,'Proceso honey, dulzor a panela'),
('Cafe Aurora Naranjo 340g',7200.00,80,'Lavado, acidez brillante'),
('Cafe Aurora Descafeinado 340g',7100.00,60,'Descafeinado con agua'),
('Cafe Aurora Espresso 1kg',17500.00,45,'Mezcla para barra'),
('Cafe Aurora Molido Fino 250g',5200.00,150,'Molienda para espresso'),
('Cafe Aurora Molido Medio 250g',5200.00,145,'Molienda para chorreador'),
('Cafe Aurora Grano Entero 1kg',16800.00,50,'Tueste del dia'),
('Capsulas Aurora x10',4300.00,200,'Compatibles Nespresso'),
('Chorreador de madera',8900.00,35,'Chorreador tradicional con bolsa'),
('Bolsa de tela para chorreador',1500.00,180,'Repuesto algodon'),
('Prensa francesa 600ml',14500.00,25,'Vidrio borosilicato'),
('Filtro V60 ceramica',11200.00,30,'Tamano 02'),
('Filtros de papel V60 x100',3600.00,120,'Sin blanquear'),
('Aeropress original',29900.00,15,'Incluye 350 filtros'),
('Molino manual conico',24500.00,18,'Fresas de acero'),
('Bascula digital 0.1g',18700.00,22,'Con temporizador'),
('Termometro de leche',6900.00,28,'Rango 0-100 C'),
('Jarra para latte 600ml',9800.00,26,'Acero inoxidable'),
('Taza Aurora 250ml',3900.00,90,'Ceramica esmaltada'),
('Taza Aurora 350ml',4500.00,85,'Ceramica esmaltada'),
('Vaso termico 470ml',12300.00,40,'Doble pared'),
('Set de 4 tazas espresso',13900.00,20,'Porcelana blanca'),
('Sirope de vainilla 750ml',5800.00,55,'Sin gluten'),
('Sirope de caramelo 750ml',5800.00,52,'Sin gluten'),
('Chocolate en polvo 500g',6400.00,48,'Cacao 70%'),
('Leche condensada 397g',2100.00,110,'Para cafe helado'),
('Galleta artesanal x6',3200.00,75,'Horneada en sitio'),
('Suscripcion mensual 1kg',16000.00,999,'Envio mensual a domicilio');

INSERT INTO clientes (nombre, email, identidad_cifrada) VALUES
('Maria Jose Alfaro Ruiz','mj.alfaro@correo.cr',pgp_sym_encrypt('2-0678-0912', :'enc_key')),
('Carlos Vargas Mora','c.vargas@correo.cr',pgp_sym_encrypt('1-1234-0567', :'enc_key')),
('Ana Lucia Rojas Cordero','al.rojas@correo.cr',pgp_sym_encrypt('4-0891-0233', :'enc_key')),
('Diego Solis Chaves','d.solis@correo.cr',pgp_sym_encrypt('2-0745-0188', :'enc_key')),
('Laura Jimenez Blanco','l.jimenez@correo.cr',pgp_sym_encrypt('1-1567-0344', :'enc_key')),
('Esteban Quiros Ramirez','e.quiros@correo.cr',pgp_sym_encrypt('3-0456-0721', :'enc_key')),
('Natalia Herrera Soto','n.herrera@correo.cr',pgp_sym_encrypt('2-0812-0455', :'enc_key')),
('Jose Pablo Ulate Arias','jp.ulate@correo.cr',pgp_sym_encrypt('5-0333-0908', :'enc_key')),
('Gabriela Mendez Leon','g.mendez@correo.cr',pgp_sym_encrypt('1-1890-0122', :'enc_key')),
('Andres Castro Navarro','a.castro@correo.cr',pgp_sym_encrypt('4-0210-0677', :'enc_key')),
('Mariana Salas Fonseca','m.salas@correo.cr',pgp_sym_encrypt('2-0999-0301', :'enc_key')),
('Rodolfo Araya Picado','r.araya@correo.cr',pgp_sym_encrypt('6-0177-0842', :'enc_key')),
('Silvia Barrantes Gomez','s.barrantes@correo.cr',pgp_sym_encrypt('3-0655-0410', :'enc_key')),
('Fernando Zamora Cruz','f.zamora@correo.cr',pgp_sym_encrypt('1-1402-0736', :'enc_key')),
('Paula Camacho Villalobos','p.camacho@correo.cr',pgp_sym_encrypt('7-0088-0529', :'enc_key'));

SELECT 'Productos cargados: ' || count(*) FROM productos;
SELECT 'Clientes cargados: ' || count(*) FROM clientes;
