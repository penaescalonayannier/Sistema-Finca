import 'package:flutter_test/flutter_test.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/providers/cart_provider.dart';

Product _product({String id = 'afp-1', double stock = 10}) => Product(
      id: id,
      code: 'P1',
      name: 'Arroz',
      price: 2,
      priceTrabajador: 1,
      stock: stock,
      fincaProductoId: 'fp-$id',
      almacenFincaProductoId: id,
    );

void main() {
  group('CartProvider stock limits', () {
    test('accepts quantities up to the available stock across lines', () {
      final cart = CartProvider();
      final product = _product(stock: 10);

      expect(cart.addProductWithWorker(product, quantity: 6, trabajadorId: 'w1'), isTrue);
      expect(cart.availableFor(product), 4);
      expect(cart.addProductWithWorker(product, quantity: 4, trabajadorId: 'w2'), isTrue);
      expect(cart.availableFor(product), 0);
    });

    test('rejects a quantity above the stock left by other lines', () {
      final cart = CartProvider();
      final product = _product(stock: 10);
      cart.addProductWithWorker(product, quantity: 6, trabajadorId: 'w1');

      expect(cart.addProductWithWorker(product, quantity: 5, trabajadorId: 'w2'), isFalse);
      expect(cart.itemCount, 1);
      expect(cart.totalQuantity, 6);
    });

    test('quantity edit ignores the edited line but counts the others', () {
      final cart = CartProvider();
      final product = _product(stock: 10);
      cart.addProductWithWorker(product, quantity: 6, trabajadorId: 'w1');
      cart.addProductWithWorker(product, quantity: 2, trabajadorId: 'w2');

      expect(cart.availableFor(product, excludeIndex: 1), 4);
      expect(cart.updateQuantity(1, 5), isFalse);
      expect(cart.items[1].quantity, 2);
      expect(cart.updateQuantity(1, 4), isTrue);
      expect(cart.items[1].quantity, 4);
    });

    test('zero quantity removes the line', () {
      final cart = CartProvider();
      cart.addProduct(_product(), quantity: 1);

      expect(cart.updateQuantity(0, 0), isTrue);
      expect(cart.isEmpty, isTrue);
    });
  });

  test('each cart line has its own id, even for the same product', () {
    final cart = CartProvider();
    final product = _product();
    cart.addProductWithWorker(product, quantity: 1, trabajadorId: 'w1');
    cart.addProductWithWorker(product, quantity: 1, trabajadorId: 'w2');

    expect(cart.items[0].product.id, cart.items[1].product.id);
    expect(cart.items[0].id, isNot(cart.items[1].id));
  });

  test('almacen catalog entries carry both ids required by the backend', () {
    final product = Product.fromAlmacenJson({
      'id': 'afp-1',
      'almacenId': 'alm-1',
      'fincaProductoId': 'fp-1',
      'productoCode': 'P1',
      'productoName': 'Arroz',
      'productoPrice': 2.5,
      'unidadMedida': 'KG',
      'stock': 7,
    });

    expect(product.id, 'afp-1');
    expect(product.almacenFincaProductoId, 'afp-1');
    expect(product.fincaProductoId, 'fp-1');
    expect(product.stock, 7);
  });
}
