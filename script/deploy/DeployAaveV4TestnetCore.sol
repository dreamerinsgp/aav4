// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Vm} from 'forge-std/Vm.sol';
import {TransparentUpgradeableProxy} from 'src/dependencies/openzeppelin/TransparentUpgradeableProxy.sol';
import {IAccessManager} from 'src/dependencies/openzeppelin/IAccessManager.sol';
import {Roles} from 'src/libraries/types/Roles.sol';
import {IHub} from 'src/hub/interfaces/IHub.sol';
import {IHubConfigurator} from 'src/hub/interfaces/IHubConfigurator.sol';
import {HubConfigurator} from 'src/hub/HubConfigurator.sol';
import {
  AssetInterestRateStrategy,
  IAssetInterestRateStrategy
} from 'src/hub/AssetInterestRateStrategy.sol';
import {ISpoke} from 'src/spoke/interfaces/ISpoke.sol';
import {ISpokeConfigurator} from 'src/spoke/interfaces/ISpokeConfigurator.sol';
import {SpokeConfigurator} from 'src/spoke/SpokeConfigurator.sol';
import {IPriceFeed} from 'src/spoke/interfaces/IPriceFeed.sol';
import {IAaveOracle} from 'src/spoke/interfaces/IAaveOracle.sol';
import {ITreasurySpoke} from 'src/spoke/interfaces/ITreasurySpoke.sol';

/// @dev Init selectors for `abi.encodeCall` (implementations live in `src/**`, deployed via `vm.deployCode` to avoid mixing IR/optimizer profiles in this file).
interface IHubInstanceInitialize {
  function initialize(address authority) external;
}

interface ISpokeInstanceInitialize {
  function initialize(address authority) external;
}

interface ITreasurySpokeInstanceInitialize {
  function initialize(address owner) external;
}

/// @notice Minimal helpers to deploy Hub + one Spoke + treasury + test assets.
library DeployAaveV4TestnetCore {
  uint40 internal constant MAX_ALLOWED_SPOKE_CAP = type(uint40).max;
  uint24 internal constant MAX_ALLOWED_COLLATERAL_RISK = 1000_00;
  uint16 internal constant MAX_USER_RESERVES = type(uint16).max;

  struct Deployed {
    IAccessManager accessManager;
    IHub hub;
    AssetInterestRateStrategy irStrategy;
    ITreasurySpoke treasurySpoke;
    IAaveOracle oracle;
    ISpoke spoke;
    address weth;
    address usdx;
    uint256 wethAssetId;
    uint256 usdxAssetId;
    uint256 wethReserveId;
    uint256 usdxReserveId;
  }

  function deployProxiedHub(
    Vm vm_,
    address accessManager,
    address proxyAdmin
  ) internal returns (IHub hub) {
    address impl = vm_.deployCode('src/hub/instances/HubInstance.sol:HubInstance');
    hub = IHub(
      address(
        new TransparentUpgradeableProxy(
          impl,
          proxyAdmin,
          abi.encodeCall(IHubInstanceInitialize.initialize, (accessManager))
        )
      )
    );
  }

  /// @param impl Spoke implementation (`new SpokeInstance(...)` in the script; not loaded via `vm.deployCode` due to IR/linking).
  function deployProxiedSpoke(
    address impl,
    address accessManager,
    address proxyAdmin
  ) internal returns (ISpoke spoke) {
    spoke = ISpoke(
      address(
        new TransparentUpgradeableProxy(
          impl,
          proxyAdmin,
          abi.encodeCall(ISpokeInstanceInitialize.initialize, (accessManager))
        )
      )
    );
  }

  function deployTreasurySpoke(
    Vm vm_,
    address proxyAdmin,
    address treasuryOwner
  ) internal returns (ITreasurySpoke) {
    address impl = vm_.deployCode(
      'src/spoke/instances/TreasurySpokeInstance.sol:TreasurySpokeInstance'
    );
    return
      ITreasurySpoke(
        address(
          new TransparentUpgradeableProxy(
            impl,
            proxyAdmin,
            abi.encodeCall(ITreasurySpokeInstanceInitialize.initialize, (treasuryOwner))
          )
        )
      );
  }

  /// @dev Mirrors `tests/setup/Base.t.sol` role wiring so admin can configure hub/spoke directly.
  function configureRoles(IAccessManager manager, IHub hub, ISpoke spoke, address admin) internal {
    manager.grantRole(Roles.HUB_ADMIN_ROLE, admin, 0);
    manager.grantRole(Roles.SPOKE_ADMIN_ROLE, admin, 0);
    manager.grantRole(Roles.USER_POSITION_UPDATER_ROLE, admin, 0);
    manager.grantRole(Roles.DEFICIT_ELIMINATOR_ROLE, admin, 0);

    {
      bytes4[] memory selectors = new bytes4[](7);
      selectors[0] = ISpoke.updateLiquidationConfig.selector;
      selectors[1] = ISpoke.addReserve.selector;
      selectors[2] = ISpoke.updateReserveConfig.selector;
      selectors[3] = ISpoke.updateDynamicReserveConfig.selector;
      selectors[4] = ISpoke.addDynamicReserveConfig.selector;
      selectors[5] = ISpoke.updatePositionManager.selector;
      selectors[6] = ISpoke.updateReservePriceSource.selector;
      manager.setTargetFunctionRole(address(spoke), selectors, Roles.SPOKE_ADMIN_ROLE);
    }
    {
      bytes4[] memory selectors = new bytes4[](2);
      selectors[0] = ISpoke.updateUserDynamicConfig.selector;
      selectors[1] = ISpoke.updateUserRiskPremium.selector;
      manager.setTargetFunctionRole(address(spoke), selectors, Roles.USER_POSITION_UPDATER_ROLE);
    }
    {
      bytes4[] memory selectors = new bytes4[](6);
      selectors[0] = IHub.addAsset.selector;
      selectors[1] = IHub.updateAssetConfig.selector;
      selectors[2] = IHub.addSpoke.selector;
      selectors[3] = IHub.updateSpokeConfig.selector;
      selectors[4] = IHub.setInterestRateData.selector;
      selectors[5] = IHub.mintFeeShares.selector;
      manager.setTargetFunctionRole(address(hub), selectors, Roles.HUB_ADMIN_ROLE);
    }
    {
      bytes4[] memory selectors = new bytes4[](1);
      selectors[0] = IHub.eliminateDeficit.selector;
      manager.setTargetFunctionRole(address(hub), selectors, Roles.DEFICIT_ELIMINATOR_ROLE);
    }

    address hubConfigurator = address(new HubConfigurator(address(manager)));
    address spokeConfigurator = address(new SpokeConfigurator(address(manager)));

    manager.grantRole(Roles.HUB_ADMIN_ROLE, hubConfigurator, 0);
    manager.grantRole(Roles.SPOKE_ADMIN_ROLE, spokeConfigurator, 0);
    manager.grantRole(Roles.HUB_CONFIGURATOR_ROLE, admin, 0);
    manager.grantRole(Roles.SPOKE_CONFIGURATOR_ROLE, admin, 0);

    {
      bytes4[] memory selectors = new bytes4[](22);
      selectors[0] = IHubConfigurator.updateLiquidityFee.selector;
      selectors[1] = IHubConfigurator.updateFeeReceiver.selector;
      selectors[2] = IHubConfigurator.updateFeeConfig.selector;
      selectors[3] = IHubConfigurator.updateInterestRateStrategy.selector;
      selectors[4] = IHubConfigurator.updateReinvestmentController.selector;
      selectors[5] = IHubConfigurator.resetAssetCaps.selector;
      selectors[6] = IHubConfigurator.deactivateAsset.selector;
      selectors[7] = IHubConfigurator.haltAsset.selector;
      selectors[8] = IHubConfigurator.addSpoke.selector;
      selectors[9] = IHubConfigurator.addSpokeToAssets.selector;
      selectors[10] = IHubConfigurator.updateSpokeActive.selector;
      selectors[11] = IHubConfigurator.updateSpokeHalted.selector;
      selectors[12] = IHubConfigurator.updateSpokeAddCap.selector;
      selectors[13] = IHubConfigurator.updateSpokeDrawCap.selector;
      selectors[14] = IHubConfigurator.updateSpokeRiskPremiumThreshold.selector;
      selectors[15] = IHubConfigurator.updateSpokeCaps.selector;
      selectors[16] = IHubConfigurator.deactivateSpoke.selector;
      selectors[17] = IHubConfigurator.haltSpoke.selector;
      selectors[18] = IHubConfigurator.resetSpokeCaps.selector;
      selectors[19] = IHubConfigurator.updateInterestRateData.selector;
      selectors[20] = IHubConfigurator.addAsset.selector;
      selectors[21] = IHubConfigurator.addAssetWithDecimals.selector;
      manager.setTargetFunctionRole(hubConfigurator, selectors, Roles.HUB_CONFIGURATOR_ROLE);
    }
    {
      bytes4[] memory selectors = new bytes4[](24);
      selectors[0] = ISpokeConfigurator.updateReservePriceSource.selector;
      selectors[1] = ISpokeConfigurator.updateLiquidationTargetHealthFactor.selector;
      selectors[2] = ISpokeConfigurator.updateHealthFactorForMaxBonus.selector;
      selectors[3] = ISpokeConfigurator.updateLiquidationBonusFactor.selector;
      selectors[4] = ISpokeConfigurator.updateLiquidationConfig.selector;
      selectors[5] = ISpokeConfigurator.addReserve.selector;
      selectors[6] = ISpokeConfigurator.updatePaused.selector;
      selectors[7] = ISpokeConfigurator.updateFrozen.selector;
      selectors[8] = ISpokeConfigurator.updateBorrowable.selector;
      selectors[9] = ISpokeConfigurator.updateReceiveSharesEnabled.selector;
      selectors[10] = ISpokeConfigurator.updateCollateralRisk.selector;
      selectors[11] = ISpokeConfigurator.addCollateralFactor.selector;
      selectors[12] = ISpokeConfigurator.updateCollateralFactor.selector;
      selectors[13] = ISpokeConfigurator.addMaxLiquidationBonus.selector;
      selectors[14] = ISpokeConfigurator.updateMaxLiquidationBonus.selector;
      selectors[15] = ISpokeConfigurator.addLiquidationFee.selector;
      selectors[16] = ISpokeConfigurator.updateLiquidationFee.selector;
      selectors[17] = ISpokeConfigurator.addDynamicReserveConfig.selector;
      selectors[18] = ISpokeConfigurator.updateDynamicReserveConfig.selector;
      selectors[19] = ISpokeConfigurator.pauseAllReserves.selector;
      selectors[20] = ISpokeConfigurator.freezeAllReserves.selector;
      selectors[21] = ISpokeConfigurator.pauseReserve.selector;
      selectors[22] = ISpokeConfigurator.freezeReserve.selector;
      selectors[23] = ISpokeConfigurator.updatePositionManager.selector;
      manager.setTargetFunctionRole(spokeConfigurator, selectors, Roles.SPOKE_CONFIGURATOR_ROLE);
    }
  }

  /// @return d Updated deployment record (asset and reserve ids filled in).
  function configureMinimalMarket(
    Deployed memory d,
    IPriceFeed wethFeed,
    IPriceFeed usdxFeed
  ) internal returns (Deployed memory) {
    IHub.SpokeConfig memory spokeConfig = IHub.SpokeConfig({
      active: true,
      halted: false,
      addCap: MAX_ALLOWED_SPOKE_CAP,
      drawCap: MAX_ALLOWED_SPOKE_CAP,
      riskPremiumThreshold: MAX_ALLOWED_COLLATERAL_RISK
    });

    bytes memory encodedIrData = abi.encode(
      IAssetInterestRateStrategy.InterestRateData({
        optimalUsageRatio: 90_00,
        baseDrawnRate: 5_00,
        rateGrowthBeforeOptimal: 5_00,
        rateGrowthAfterOptimal: 5_00
      })
    );

    d.hub.addAsset(d.weth, 18, address(d.treasurySpoke), address(d.irStrategy), encodedIrData);
    d.wethAssetId = 0;
    d.hub.updateAssetConfig(
      d.wethAssetId,
      IHub.AssetConfig({
        liquidityFee: 10_00,
        feeReceiver: address(d.treasurySpoke),
        irStrategy: address(d.irStrategy),
        reinvestmentController: address(0)
      }),
      new bytes(0)
    );

    d.hub.addAsset(d.usdx, 6, address(d.treasurySpoke), address(d.irStrategy), encodedIrData);
    d.usdxAssetId = 1;
    d.hub.updateAssetConfig(
      d.usdxAssetId,
      IHub.AssetConfig({
        liquidityFee: 5_00,
        feeReceiver: address(d.treasurySpoke),
        irStrategy: address(d.irStrategy),
        reinvestmentController: address(0)
      }),
      new bytes(0)
    );

    d.spoke.updateLiquidationConfig(
      ISpoke.LiquidationConfig({
        targetHealthFactor: 1.05e18,
        healthFactorForMaxBonus: 0.7e18,
        liquidationBonusFactor: 20_00
      })
    );

    ISpoke.ReserveConfig memory baseCfg = ISpoke.ReserveConfig({
      paused: false,
      frozen: false,
      borrowable: true,
      receiveSharesEnabled: true,
      collateralRisk: 15_00
    });

    ISpoke.DynamicReserveConfig memory dynWeth = ISpoke.DynamicReserveConfig({
      collateralFactor: 80_00,
      maxLiquidationBonus: 105_00,
      liquidationFee: 10_00
    });
    ISpoke.DynamicReserveConfig memory dynUsdx = ISpoke.DynamicReserveConfig({
      collateralFactor: 78_00,
      maxLiquidationBonus: 101_00,
      liquidationFee: 12_00
    });

    d.wethReserveId = d.spoke.addReserve(
      address(d.hub),
      d.wethAssetId,
      address(wethFeed),
      baseCfg,
      dynWeth
    );
    d.usdxReserveId = d.spoke.addReserve(
      address(d.hub),
      d.usdxAssetId,
      address(usdxFeed),
      baseCfg,
      dynUsdx
    );

    d.hub.addSpoke(d.wethAssetId, address(d.spoke), spokeConfig);
    d.hub.addSpoke(d.usdxAssetId, address(d.spoke), spokeConfig);

    return d;
  }
}
