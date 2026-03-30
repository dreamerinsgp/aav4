// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from 'src/dependencies/openzeppelin/ERC20.sol';

/// @notice Simple mintable ERC20 for testnet deploy scripts (replaces `TestnetERC20` test helper).
contract MintableERC20 is ERC20 {
  uint8 private immutable _decimals;

  constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
    _decimals = decimals_;
  }

  function decimals() public view override returns (uint8) {
    return _decimals;
  }

  function mint(address to, uint256 amount) external {
    _mint(to, amount);
  }
}
