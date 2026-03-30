// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from 'forge-std/Script.sol';
import {WETH9} from 'src/dependencies/weth/WETH9.sol';
import {MintableERC20} from './mocks/MintableERC20.sol';
import {MockPriceFeed} from './mocks/MockPriceFeed.sol';
import {AccessManagerEnumerable} from 'src/access/AccessManagerEnumerable.sol';
import {DeployAaveV4TestnetCore} from './deploy/DeployAaveV4TestnetCore.sol';
import {AssetInterestRateStrategy} from 'src/hub/AssetInterestRateStrategy.sol';
import {AaveOracle} from 'src/spoke/AaveOracle.sol';
import {SpokeInstance} from 'src/spoke/instances/SpokeInstance.sol';
import {IPriceFeed} from 'src/spoke/interfaces/IPriceFeed.sol';
import {IHub} from 'src/hub/interfaces/IHub.sol';
import {ISpoke} from 'src/spoke/interfaces/ISpoke.sol';
import {IAaveOracle} from 'src/spoke/interfaces/IAaveOracle.sol';
import {ITreasurySpoke} from 'src/spoke/interfaces/ITreasurySpoke.sol';
import {IAccessManager} from 'src/dependencies/openzeppelin/IAccessManager.sol';

/// @notice Deploy minimal Hub + Spoke + WETH + USDX + mock feeds for testnet experiments.
/// @dev Set PRIVATE_KEY and RPC (e.g. TESTNET_RPC_URL) in the environment before broadcasting.
contract DeployAaveV4Testnet is Script {
  /// @dev `vm.envUint("PRIVATE_KEY")` requires a `0x` prefix; many tools export 64 hex chars without it.
  function _loadPrivateKey() internal view returns (uint256 pk) {
    string memory s = vm.envString('PRIVATE_KEY');
    bytes memory b = bytes(s);
    if (b.length == 64) {
      return uint256(bytes32(vm.parseBytes(string.concat('0x', s))));
    }
    if (b.length == 66 && b[0] == '0' && b[1] == 'x') {
      return uint256(bytes32(vm.parseBytes(s)));
    }
    return vm.envUint('PRIVATE_KEY');
  }

  function run() external {
    uint256 pk = _loadPrivateKey();
    address deployer = vm.addr(pk);

    vm.startBroadcast(pk);

    WETH9 weth = new WETH9();
    MintableERC20 usdx = new MintableERC20('USDX', 'USDX', 6);
    MockPriceFeed wethFeed = new MockPriceFeed(8, 'WETH/USD', 2000e8);
    MockPriceFeed usdxFeed = new MockPriceFeed(8, 'USDX/USD', 1e8);

    AccessManagerEnumerable accessManager = new AccessManagerEnumerable(deployer);
    IHub hub = DeployAaveV4TestnetCore.deployProxiedHub(vm, address(accessManager), deployer);
    AssetInterestRateStrategy irStrategy = new AssetInterestRateStrategy(address(hub));
    ITreasurySpoke treasury = DeployAaveV4TestnetCore.deployTreasurySpoke(vm, deployer, deployer);

    AaveOracle oracle = new AaveOracle(8);
    SpokeInstance spokeImpl = new SpokeInstance(address(oracle), type(uint16).max);
    ISpoke spoke = DeployAaveV4TestnetCore.deployProxiedSpoke(
      address(spokeImpl),
      address(accessManager),
      deployer
    );

    // Cannot use vm.startPrank inside startBroadcast — txs are already `from` deployer.
    oracle.setSpoke(address(spoke));
    DeployAaveV4TestnetCore.configureRoles(
      IAccessManager(address(accessManager)),
      hub,
      spoke,
      deployer
    );

    DeployAaveV4TestnetCore.Deployed memory d;
    d.accessManager = IAccessManager(address(accessManager));
    d.hub = hub;
    d.irStrategy = irStrategy;
    d.treasurySpoke = treasury;
    d.oracle = IAaveOracle(address(oracle));
    d.spoke = spoke;
    d.weth = address(weth);
    d.usdx = address(usdx);

    d = DeployAaveV4TestnetCore.configureMinimalMarket(
      d,
      IPriceFeed(address(wethFeed)),
      IPriceFeed(address(usdxFeed))
    );

    vm.stopBroadcast();

    _log(d);
  }

  function _log(DeployAaveV4TestnetCore.Deployed memory d) internal view {
    console2.log('=== Aave V4 testnet (minimal) ===');
    console2.log('accessManager', address(d.accessManager));
    console2.log('hub', address(d.hub));
    console2.log('irStrategy', address(d.irStrategy));
    console2.log('treasurySpoke', address(d.treasurySpoke));
    console2.log('oracle', address(d.oracle));
    console2.log('spoke', address(d.spoke));
    console2.log('WETH', d.weth);
    console2.log('USDX', d.usdx);
    console2.log('wethAssetId', d.wethAssetId);
    console2.log('usdxAssetId', d.usdxAssetId);
    console2.log('wethReserveId', d.wethReserveId);
    console2.log('usdxReserveId', d.usdxReserveId);
  }
}
